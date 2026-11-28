#!/bin/sh
# Runs the start-up scripts in /docker-entrypoint.d (in name order), then
# hands over to the command. Set NGINX_ENTRYPOINT_QUIET_LOGS=1 to silence it.
set -eu

log() {
    if [ -z "${NGINX_ENTRYPOINT_QUIET_LOGS:-}" ]; then
        echo "docker-entrypoint: $*" >&2
    fi
}

if [ "${1:-}" = "nginx" ]; then
    for script in /docker-entrypoint.d/*.sh; do
        [ -e "$script" ] || continue
        if [ -x "$script" ]; then
            log "running $script"
            "$script"
        else
            log "skipping $script (not executable)"
        fi
    done
fi

exec "$@"
