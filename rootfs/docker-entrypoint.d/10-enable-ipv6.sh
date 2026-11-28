#!/bin/sh
# Enables the "#ipv6#" listen lines of the default site when the container
# has an IPv6 stack. Listening on [::] without one would stop nginx starting.
set -eu

conf=/etc/nginx/conf.d/default.conf

log() {
    if [ -z "${NGINX_ENTRYPOINT_QUIET_LOGS:-}" ]; then
        echo "10-enable-ipv6: $*" >&2
    fi
}

[ -f "$conf" ] || exit 0
grep -q '#ipv6# ' "$conf" || exit 0

if [ ! -f /proc/net/if_inet6 ]; then
    log "no IPv6 in this container, listening on IPv4 only"
    exit 0
fi

if [ ! -w "$conf" ] || [ ! -w "$(dirname "$conf")" ]; then
    log "$conf is read-only, listening on IPv4 only"
    exit 0
fi

sed -i 's/#ipv6# //' "$conf"
log "IPv6 listeners enabled in $conf"
