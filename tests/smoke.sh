#!/usr/bin/env bash
# Starts the image with a locked-down runtime (read-only root filesystem, all
# capabilities dropped) and checks what the README promises.
#
# Usage: tests/smoke.sh IMAGE
#
# The HTTP/3 check needs Python with aioquic (pip install -r
# tests/requirements.txt). Point PYTHON at that interpreter. Without aioquic
# the check is skipped, unless REQUIRE_HTTP3=1 makes that a failure.
set -euo pipefail

image="${1:?usage: tests/smoke.sh IMAGE}"
python="${PYTHON:-python3}"
name="nginx-smoke-$$"
http_port="${HTTP_PORT:-18080}"
https_port="${HTTPS_PORT:-18443}"
here="$(cd "$(dirname "$0")" && pwd)"
failures=0

cleanup() {
    if [ "$failures" -ne 0 ]; then
        echo "--- container logs" >&2
        docker logs "$name" >&2 2>&1 || true
    fi
    docker rm -f "$name" >/dev/null 2>&1 || true
}
trap cleanup EXIT

pass() { echo "ok    $1"; }
fail() { echo "FAIL  $1" >&2; failures=$((failures + 1)); }
check() {
    local description="$1"
    shift
    if "$@" >/dev/null 2>&1; then pass "$description"; else fail "$description"; fi
}

fetch() { curl --silent --show-error --insecure --noproxy '*' --max-time 10 "$@"; }

docker run --detach --name "$name" \
    --read-only \
    --tmpfs /tmp \
    --tmpfs /etc/nginx/certs:uid=101,gid=101 \
    --cap-drop ALL \
    --security-opt no-new-privileges \
    --publish "127.0.0.1:${http_port}:80/tcp" \
    --publish "127.0.0.1:${https_port}:443/tcp" \
    --publish "127.0.0.1:${https_port}:443/udp" \
    "$image" >/dev/null

# Up to 30 seconds: start-up under QEMU emulation (arm/v7 in CI) is slow.
for _ in $(seq 1 60); do
    fetch --output /dev/null "http://127.0.0.1:${http_port}/healthz" 2>/dev/null && break
    sleep 0.5
done

if [ "$(docker inspect --format '{{.State.Running}}' "$name")" != true ]; then
    fail "container starts"
    echo "the container exited during start-up" >&2
    exit 1
fi
pass "container starts"

build_info="$(docker exec "$name" nginx -V 2>&1)"
http_base="http://127.0.0.1:${http_port}"
https_base="https://127.0.0.1:${https_port}"

check "runs as UID 101, not root" test "$(docker exec "$name" id -u)" = 101
check "master process is not root" test "$(docker exec "$name" stat -c %u /proc/1)" = 101
check "configuration is valid" docker exec "$name" nginx -t
check "built with the HTTP/3 module" grep -q -- --with-http_v3_module <<<"$build_info"
check "built with Brotli" grep -q ngx_brotli <<<"$build_info"
check "built with headers-more" grep -q headers-more <<<"$build_info"
check "image health check passes" docker exec "$name" wget -q -O /dev/null http://127.0.0.1:8080/healthz
check "status page answers on loopback" docker exec "$name" wget -q -O /dev/null http://127.0.0.1:8080/nginx_status

check "HTTP /healthz returns 200" test "$(fetch --output /dev/null --write-out '%{http_code}' "$http_base/healthz")" = 200
check "HTTP redirects to HTTPS with 308" test "$(fetch --output /dev/null --write-out '%{http_code}' "$http_base/page")" = 308
check "HTTP/1.1 over TLS returns 200" test "$(fetch --http1.1 --output /dev/null --write-out '%{http_code} %{http_version}' "$https_base/")" = "200 1.1"
check "HTTP/2 returns 200" test "$(fetch --http2 --output /dev/null --write-out '%{http_code} %{http_version}' "$https_base/")" = "200 2"

headers="$(fetch --output /dev/null --dump-header - "$https_base/")"
check "Alt-Svc advertises HTTP/3" grep -qi '^alt-svc: h3=' <<<"$headers"
check "X-Content-Type-Options is set" grep -qi '^x-content-type-options: nosniff' <<<"$headers"
if grep -qi '^server:' <<<"$headers"; then fail "Server header is removed"; else pass "Server header is removed"; fi

check "Brotli compression" grep -qi '^content-encoding: br' \
    <<<"$(fetch --header 'Accept-Encoding: br' --output /dev/null --dump-header - "$https_base/")"
check "gzip compression" grep -qi '^content-encoding: gzip' \
    <<<"$(fetch --header 'Accept-Encoding: gzip' --output /dev/null --dump-header - "$https_base/")"

if "$python" -c 'import aioquic' 2>/dev/null; then
    check "HTTP/3 over QUIC returns 200" "$python" "$here/h3_check.py" 127.0.0.1 "$https_port" /
elif [ "${REQUIRE_HTTP3:-0}" = 1 ]; then
    fail "HTTP/3 over QUIC returns 200 (aioquic is not installed)"
else
    echo "skip  HTTP/3 over QUIC (aioquic is not installed)"
fi

check "stops gracefully" docker stop --time 10 "$name"
check "exit code is 0" test "$(docker inspect --format '{{.State.ExitCode}}' "$name")" = 0

# The run above has a read-only root filesystem, where the default site stays
# on IPv4. This one may enable the IPv6 listeners, so it covers that path.
check "starts with a writable root filesystem" docker run --rm "$image" nginx -t

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed" >&2
    exit 1
fi
echo "all checks passed"
