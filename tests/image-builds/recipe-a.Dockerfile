# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 The Linux Foundation

FROM alpine:3.25@sha256:69447917796609cfd4bc55d0e4989e311549510ca3c5ee4eb768e25dce5f78bc AS ca
FROM debian:trixie-slim@sha256:a29215f6a35e51e22adffa17f89e9d2ef06214e64a2bad10d765c46aea49f11f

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
