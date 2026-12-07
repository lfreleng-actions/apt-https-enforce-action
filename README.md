<!--
SPDX-License-Identifier: Apache-2.0
SPDX-FileCopyrightText: 2025 The Linux Foundation
-->

# Enforce HTTPS for APT

Run this action before installing packages on a Debian or Ubuntu runner.
It switches APT sources to HTTPS and refreshes the package indexes with
`apt-get update --error-on=any`. Package signatures do not prevent an
on-path attacker from replaying a stale, signed index over HTTP. HTTPS
also protects the package requests from observation in transit.

## Runner usage

Replace `<commit-sha>` with the commit of the action you want to use.

```yaml
steps:
  - name: Enforce HTTPS for APT
    id: apt
    uses: lfreleng-actions/apt-https-enforce-action@<commit-sha>
    with:
      http_fallback_override: ${{ vars.APT_HTTP_FALLBACK }}
```

The action requires `sudo` and the runner's CA trust store. It checks
`/etc/apt/sources.list`, `.list` and deb822 `.sources` fragments under
`/etc/apt/sources.list.d`, and any local `mirror+file:` lists they name.
It rejects remote mirror lists because it cannot verify their entries.
Comments, signing options and non-HTTP URIs stay intact.

On GitHub's Ubuntu runners, an APT source can point to
`mirror+file:/etc/apt/apt-mirrors.txt` rather than to an HTTP endpoint.
The mirror list can include `azure.archive.ubuntu.com` and the Canonical
archive on amd64. The Ubuntu arm64 image uses `ports.ubuntu.com` and
ships `/etc/apt/apt-mirrors.txt` with `http://` entries, but no APT source
names that file, so the action leaves it untouched. The
**Record the hosted image's APT sources** CI step logs the image version
and actual source files on each architecture before the action changes them.

### Emergency fallback

| Input                    | Default | Enables fallback when set to `true` by |
| ------------------------ | ------- | -------------------------------------- |
| `http_fallback`          | `false` | The workflow author                    |
| `http_fallback_override` | empty   | The operator via `APT_HTTP_FALLBACK`   |

Set `APT_HTTP_FALLBACK` to `true` as a repository or organisation Actions
variable to enable fallback on the next run. Unset it when HTTPS works
again. The caller passes the variable in as shown above; the action
does not look it up. Valid values are `true`, `false`, and empty.

The action tries HTTPS first, regardless of either switch. If the
HTTPS update fails, it restores the original sources. A retry requires
both a source that originally used HTTP and permission to fall back.
The retry writes a warning annotation and job summary with
the enabling switch and the HTTP hosts that APT reports reaching. An
on-path attacker can provoke this downgrade by blocking HTTPS. Under
`harden-runner` with `egress-policy: block`, the retry needs the HTTP
host and port (default `:80`) in the allow-list.

### Outputs

| Name                  | Value                                           |
| --------------------- | ----------------------------------------------- |
| `transport`           | `https`, or `http` if the action fell back      |
| `fallback_enabled`    | `true` or `false`                               |
| `fallback_source`     | `input`, `override` (wins ties), or `none`      |
| `container_bootstrap` | Absolute path to the container bootstrap script |

## Container usage

Minimal Ubuntu and Debian images may not ship a CA bundle. Mount the
host bundle at a separate path so installing `ca-certificates` can write
the container's own trust store. The bootstrap uses the scripts in the
action directory, so mount that directory and the bundle with `readonly`.

```yaml
- name: Bootstrap container APT
  shell: bash
  env:
    BOOTSTRAP: ${{ steps.apt.outputs.container_bootstrap }}
  run: |
    action_dir=$(dirname "$BOOTSTRAP")
    host_ca=/etc/ssl/certs/ca-certificates.crt
    docker run --rm \
      --mount "type=bind,src=$action_dir,dst=/action,readonly" \
      --mount "type=bind,src=$host_ca,dst=/run/host-ca.pem,readonly" \
      ubuntu:24.04 sh "/action/$(basename "$BOOTSTRAP")" /run/host-ca.pem
```

The bootstrap runs as root in the container. It uses the mounted bundle
for the first update and the `ca-certificates` installation, then runs
another update using the container's own trust store. Pass the fallback
input and override values as optional second and third script arguments
to enable the same HTTPS-first fallback inside the container. Successful
use prints `APT transport: https` or `APT transport: http`. Run later
package commands in the same container; the example removes it at exit.
To copy fallback warnings to the job summary, mount the step's
`GITHUB_STEP_SUMMARY` file and pass its container path in that environment
variable.

## Image builds

A Dockerfile cannot call this action or mount its runner-local
`container-bootstrap.sh` during `docker build`. Use the recipe that
matches the base image. Both recipes edit the standard APT source files
and stop before installing anything if a non-comment line anywhere under
`/etc/apt` still names `http://`, or if the check fails. Update any custom
entries the recipes don't rewrite, such as URLs in a separate mirror list.
Neither recipe falls back to HTTP. If your build needs an HTTP fallback,
add it explicitly.

### Recipe A: The base image has a CA bundle

Debian-based Python slim images already include `ca-certificates`.
Rewrite the sources, update the indexes and install in the same `RUN`.

```dockerfile
FROM python:3.13-slim-trixie

RUN set -eu; \
    deb='[[:space:]]*deb(-src)?[[:space:]]+'; \
    opts='(\[[^]]*\][[:space:]]+)?'; \
    for source in /etc/apt/sources.list /etc/apt/sources.list.d/*.list \
        /etc/apt/sources.list.d/*.sources; do \
        [ -f "$source" ] || continue; \
        case "$source" in \
            *.sources) \
                sed -Ei '/^URIs:/I s@([[:space:]:])http://@\1https://@g' \
                    "$source" ;; \
            *) sed -Ei "s@^($deb$opts)http://@\1https://@" "$source" ;; \
        esac; \
    done; \
    if grep -REn '^[[:space:]]*([^[:space:]#].*)?http://' /etc/apt; then \
        echo 'HTTP remains in /etc/apt' >&2; exit 1; \
    elif [ "$?" -ne 1 ]; then \
        echo 'Could not check /etc/apt' >&2; exit 1; \
    fi; \
    apt-get update --error-on=any; \
    apt-get install -y --no-install-recommends curl; \
    find /var/lib/apt/lists -type f -delete
```

### Recipe B: The base image has no CA bundle

Bare Ubuntu and Debian images need a temporary bundle for their first
HTTPS requests. A bind mount from a digest-pinned Alpine stage keeps the
borrowed bundle out of the final image. Dependabot's `docker` ecosystem
keeps the Alpine pin current in the [Recipe B fixture][recipe-b-fixture].

<!-- markdownlint-disable MD013 -->

```dockerfile
# syntax=docker/dockerfile:1
FROM alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 AS ca
FROM ubuntu:24.04

RUN --mount=type=bind,from=ca,source=/etc/ssl/certs/ca-certificates.crt,target=/run/bootstrap-ca.crt \
    set -eu; \
    deb='[[:space:]]*deb(-src)?[[:space:]]+'; \
    opts='(\[[^]]*\][[:space:]]+)?'; \
    for source in /etc/apt/sources.list /etc/apt/sources.list.d/*.list \
        /etc/apt/sources.list.d/*.sources; do \
        [ -f "$source" ] || continue; \
        case "$source" in \
            *.sources) \
                sed -Ei '/^URIs:/I s@([[:space:]:])http://@\1https://@g' \
                    "$source" ;; \
            *) sed -Ei "s@^($deb$opts)http://@\1https://@" "$source" ;; \
        esac; \
    done; \
    if grep -REn '^[[:space:]]*([^[:space:]#].*)?http://' /etc/apt; then \
        echo 'HTTP remains in /etc/apt' >&2; exit 1; \
    elif [ "$?" -ne 1 ]; then \
        echo 'Could not check /etc/apt' >&2; exit 1; \
    fi; \
    apt-get -oAcquire::https::CaInfo=/run/bootstrap-ca.crt \
        update --error-on=any; \
    apt-get -oAcquire::https::CaInfo=/run/bootstrap-ca.crt \
        install -y --no-install-recommends ca-certificates; \
    apt-get update --error-on=any; \
    apt-get install -y --no-install-recommends curl; \
    find /var/lib/apt/lists -type f -delete
```

<!-- markdownlint-enable MD013 -->

Recipe B uses BuildKit, the default builder in current Docker. The
`# syntax=docker/dockerfile:1` directive selects the Dockerfile frontend
that supports the mount. The second update and the `curl` installation
use the image's own trust store. Later stages based on this stage inherit
its HTTPS sources.

Under `harden-runner` with `egress-policy: block`, allow the distribution
mirrors on `:443`, as the organisation's allow-list does.

Worked examples: [lfreleng-actions/gerrit-docker-k8s#457][gerrit-build] and
[lfreleng-actions/gha-workflow-linter#545][linter-build] use Recipe A;
[lfreleng-actions/csit-build-action#46][csit-build] uses Recipe B.

[recipe-b-fixture]: tests/image-builds/recipe-b.Dockerfile
[gerrit-build]: https://github.com/lfreleng-actions/gerrit-docker-k8s/pull/457
[linter-build]: https://github.com/lfreleng-actions/gha-workflow-linter/pull/545
[csit-build]: https://github.com/lfreleng-actions/csit-build-action/pull/46

## Development

Run `sh tests/apt-https.sh` for fixture tests without `sudo` or Docker.
The testing workflow covers Ubuntu 24.04 hosted runners and the pinned
Ubuntu 24.04 and Debian trixie-slim images on amd64 and arm64.
