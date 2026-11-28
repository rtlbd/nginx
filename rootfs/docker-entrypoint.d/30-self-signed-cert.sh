#!/bin/sh
# Generates a self-signed certificate when none is mounted, so the default
# HTTPS and HTTP/3 site can start. Browsers will not trust it: mount a real
# certificate for anything beyond a local test.
set -eu

cert_dir=/etc/nginx/certs
cert="$cert_dir/fullchain.pem"
key="$cert_dir/privkey.pem"

log() {
    if [ -z "${NGINX_ENTRYPOINT_QUIET_LOGS:-}" ]; then
        echo "30-self-signed-cert: $*" >&2
    fi
}

if [ -e "$cert" ] && [ -e "$key" ]; then
    exit 0
fi

if [ -e "$cert" ] || [ -e "$key" ]; then
    log "ERROR: only one of $cert and $key exists; mount both"
    exit 1
fi

# Nothing to do if no configuration refers to the default paths.
if ! grep -rqs "$cert" /etc/nginx/nginx.conf /etc/nginx/conf.d; then
    exit 0
fi

cn="${NGINX_SELF_SIGNED_CN:-localhost}"
log "no certificate found, generating a self-signed one for '$cn'"
umask 077
if ! openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
    -days 365 -subj "/CN=$cn" \
    -addext "subjectAltName=DNS:$cn,DNS:localhost,IP:127.0.0.1" \
    -keyout "$key" -out "$cert" 2>/dev/null; then
    rm -f "$key" "$cert" 2>/dev/null || true
    echo "30-self-signed-cert: ERROR: could not write a certificate to $cert_dir." >&2
    echo "30-self-signed-cert: Mount fullchain.pem and privkey.pem there, or make the directory writable (for example a tmpfs owned by UID 101)." >&2
    exit 1
fi
