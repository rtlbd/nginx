#!/bin/sh
# Renders /etc/nginx/templates/*.template into /etc/nginx/conf.d/, replacing
# ${VAR} only for variables that are set in the environment, so nginx's own
# $variables are left alone.
set -eu

template_dir="${NGINX_ENVSUBST_TEMPLATE_DIR:-/etc/nginx/templates}"
output_dir="${NGINX_ENVSUBST_OUTPUT_DIR:-/etc/nginx/conf.d}"
suffix="${NGINX_ENVSUBST_TEMPLATE_SUFFIX:-.template}"

log() {
    if [ -z "${NGINX_ENTRYPOINT_QUIET_LOGS:-}" ]; then
        echo "20-envsubst-templates: $*" >&2
    fi
}

[ -d "$template_dir" ] || exit 0

defined_vars=$(awk 'BEGIN { for (name in ENVIRON) if (name ~ /^[A-Za-z_][A-Za-z0-9_]*$/) printf "${%s} ", name }')

for template in "$template_dir"/*"$suffix"; do
    [ -e "$template" ] || continue
    if [ ! -w "$output_dir" ]; then
        log "ERROR: $output_dir is not writable, cannot render $template"
        exit 1
    fi
    output="$output_dir/$(basename "$template" "$suffix")"
    log "rendering $template -> $output"
    envsubst "$defined_vars" < "$template" > "$output"
done
