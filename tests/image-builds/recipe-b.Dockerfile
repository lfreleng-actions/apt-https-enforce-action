# syntax=docker/dockerfile:1
# SPDX-License-Identifier: Apache-2.0
# SPDX-FileCopyrightText: 2026 The Linux Foundation

FROM alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2 AS ca
FROM ubuntu:24.04@sha256:534baea6a22c03a63003dbc8dbe78fe34bc0d7e595d9a9dc9834884ff530eb55

RUN --mount=type=bind,from=ca,source=/etc/ssl/certs/ca-certificates.crt,target=/run/bootstrap-ca.crt \
    set -eu; \
    test ! -s /etc/ssl/certs/ca-certificates.crt; \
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
