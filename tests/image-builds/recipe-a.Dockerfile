# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 The Linux Foundation

FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc AS ca
FROM debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

# The pinned Debian image has no bundle. Populate its default OpenSSL
# CA file to test a base with a trust store in place before the install.
COPY --from=ca /etc/ssl/certs/ca-certificates.crt /usr/lib/ssl/cert.pem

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
