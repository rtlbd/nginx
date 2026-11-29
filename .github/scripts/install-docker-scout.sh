#!/usr/bin/env bash
# Installs the Docker Scout CLI as a Docker CLI plugin, pinned by version and
# SHA-256.
#
# This replaces docker/scout-action, which downloads its own binary through
# the GitHub API without authentication. That API allows 60 requests an hour
# per IP address, which shared GitHub-hosted runners exhaust, so the action
# failed at random with "Unexpected HTTP response: 403". Release downloads
# from github.com are not subject to that limit, and are retried here.
#
# To upgrade: set SCOUT_VERSION and copy both linux checksums from
# https://github.com/docker/scout-cli/releases/download/v<version>/docker-scout_<version>_checksums.txt
set -euo pipefail

SCOUT_VERSION=1.30.0
SHA256_AMD64=bd8d24896d2aa0f9e01d25830ac53cfd416a3254f8fbfce2cb10bcd7a1afe152
SHA256_ARM64=4396c268e310d692e2f1aeb41945e7acbb1829e0ab3d938f0bc9304de70cffaf

case "$(uname -m)" in
    x86_64) arch=amd64 sha256="$SHA256_AMD64" ;;
    aarch64 | arm64) arch=arm64 sha256="$SHA256_ARM64" ;;
    *)
        echo "unsupported runner architecture: $(uname -m)" >&2
        exit 1
        ;;
esac

archive="docker-scout_${SCOUT_VERSION}_linux_${arch}.tar.gz"
url="https://github.com/docker/scout-cli/releases/download/v${SCOUT_VERSION}/${archive}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

curl --fail --silent --show-error --location \
    --retry 5 --retry-all-errors --retry-delay 5 \
    --output "$work/$archive" "$url"
echo "$sha256  $work/$archive" | sha256sum --check --quiet

tar -xzf "$work/$archive" -C "$work" docker-scout
plugins="${DOCKER_CONFIG:-$HOME/.docker}/cli-plugins"
mkdir -p "$plugins"
install -m 0755 "$work/docker-scout" "$plugins/docker-scout"
docker scout version
