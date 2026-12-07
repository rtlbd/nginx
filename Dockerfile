# nginx built from source: HTTP/1.1 + HTTP/2 + HTTP/3 (QUIC), Brotli,
# headers-more, running as a non-root user.
#
# Every source is pinned: the nginx tarball by SHA-256, the modules by full
# git commit. To upgrade, change the versions below (see README, "Upgrading").

ARG NGINX_VERSION=1.31.10

# Both stages start from this one. The tag is written out rather than passed
# as a build argument so that Dependabot can update it.
FROM alpine:3.24 AS base

# ---------------------------------------------------------------- build stage
FROM base AS build

ARG NGINX_VERSION
ARG NGINX_SHA256=a9b690957fca84abdae8a9b52d66b1bb459282d7f01fe4b94b498ed8e977bdb3
# google/ngx_brotli, master
ARG NGX_BROTLI_COMMIT=53e0fb55f250f48fe80c0ddbf6c0f7103cdbaae1
# openresty/headers-more-nginx-module, tag v0.42
ARG HEADERS_MORE_COMMIT=e30b10e0bb1cfb042d76ba3a865410ff95d65660

RUN apk add --no-cache \
        build-base \
        cmake \
        linux-headers \
        openssl-dev \
        pcre2-dev \
        zlib-dev

ADD --checksum=sha256:${NGINX_SHA256} \
    https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz /usr/src/nginx.tar.gz
ADD https://github.com/google/ngx_brotli.git#${NGX_BROTLI_COMMIT} /usr/src/ngx_brotli
ADD https://github.com/openresty/headers-more-nginx-module.git#${HEADERS_MORE_COMMIT} /usr/src/headers-more

# The Brotli library is linked statically, so the runtime image needs no
# extra package for it.
RUN cmake -S /usr/src/ngx_brotli/deps/brotli -B /usr/src/ngx_brotli/deps/brotli/out \
        -DCMAKE_BUILD_TYPE=Release \
        -DBUILD_SHARED_LIBS=OFF \
        -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    && cmake --build /usr/src/ngx_brotli/deps/brotli/out \
        --target brotlienc brotlicommon -j "$(nproc)"

# pid, lock and temp paths live under /tmp so the image runs unchanged with a
# read-only root filesystem (only /tmp has to be writable).
WORKDIR /usr/src/nginx
RUN tar -xzf /usr/src/nginx.tar.gz --strip-components=1 \
    && ./configure \
        --prefix=/etc/nginx \
        --sbin-path=/usr/sbin/nginx \
        --modules-path=/usr/lib/nginx/modules \
        --conf-path=/etc/nginx/nginx.conf \
        --error-log-path=/var/log/nginx/error.log \
        --http-log-path=/var/log/nginx/access.log \
        --pid-path=/tmp/nginx.pid \
        --lock-path=/tmp/nginx.lock \
        --http-client-body-temp-path=/tmp/nginx-client-body \
        --http-proxy-temp-path=/tmp/nginx-proxy \
        --http-fastcgi-temp-path=/tmp/nginx-fastcgi \
        --http-uwsgi-temp-path=/tmp/nginx-uwsgi \
        --http-scgi-temp-path=/tmp/nginx-scgi \
        --user=nginx \
        --group=nginx \
        --with-compat \
        --with-file-aio \
        --with-threads \
        --with-http_ssl_module \
        --with-http_v2_module \
        --with-http_v3_module \
        --with-http_realip_module \
        --with-http_gzip_static_module \
        --with-http_gunzip_module \
        --with-http_stub_status_module \
        --with-http_auth_request_module \
        --with-http_addition_module \
        --with-http_sub_module \
        --with-http_slice_module \
        --with-http_secure_link_module \
        --with-stream \
        --with-stream_ssl_module \
        --with-stream_ssl_preread_module \
        --with-stream_realip_module \
        --add-module=/usr/src/ngx_brotli \
        --add-module=/usr/src/headers-more \
        --with-cc-opt='-O2 -fstack-clash-protection -Wformat -Werror=format-security' \
        --with-ld-opt='-Wl,-z,relro,-z,now -Wl,--as-needed' \
    && make -j "$(nproc)" \
    && make install DESTDIR=/rootfs \
    && strip /rootfs/usr/sbin/nginx \
    && rm -rf /rootfs/etc/nginx/html /rootfs/etc/nginx/*.default \
        /rootfs/etc/nginx/nginx.conf /rootfs/var /rootfs/tmp

# -------------------------------------------------------------- runtime stage
FROM base

ARG NGINX_VERSION
ENV NGINX_VERSION=${NGINX_VERSION}

# UID/GID 101 matches the official nginx images, so existing volume
# ownership keeps working. The user and group are created before any package
# is installed or upgraded: busybox 1.37.0-r32 and later add a "klogd" system
# group in their install script, which takes the first free system GID, 101,
# and "addgroup -g 101" then fails. Created first, nginx keeps 101 and klogd
# gets the next free GID.
#
# "apk upgrade" matters: the Alpine base image is only rebuilt for Alpine
# point releases, so the packages it ships (musl, zlib, ...) can be behind
# the repository's security fixes. "apk add" alone would keep them.
#
# Packages from Alpine 3.25: vulnerability databases (Docker Scout among
# them) list some fixes only as the version in Alpine 3.25 and flag the image
# even where 3.24 has the fix, or has none yet. These packages are taken from
# the 3.25 repository for this one command:
#
# - musl 1.2.6-r6 or later, for CVE-2026-107891 (patched in 3.24's
#   1.2.6-r3; listed as fixed in 1.2.6-r6). Same ABI, no dependencies.
# - busybox 1.38.0-r9 or later, for CVE-2026-140044 (listed as fixed in
#   1.38.0-r9; Alpine 3.24 has 1.37.0). It depends only on musl.
#   busybox-binsh and ssl_client are built from the same source and must
#   match its version; ssl_client links against libssl.so.3 and
#   libcrypto.so.3, which 3.24's OpenSSL provides.
#
# Remove ALPINE_3_25_REPOSITORY once the base image is alpine:3.25 or later.
ARG ALPINE_3_25_REPOSITORY=https://dl-cdn.alpinelinux.org/alpine/v3.25/main
RUN addgroup -g 101 -S nginx \
    && adduser -S -D -H -u 101 -h /var/cache/nginx -s /sbin/nologin -G nginx -g nginx nginx \
    && apk upgrade --no-cache \
    && apk add --no-cache --repository "${ALPINE_3_25_REPOSITORY}" \
        'musl>=1.2.6-r6' 'musl-utils>=1.2.6-r6' \
        'busybox>=1.38.0-r9' 'busybox-binsh>=1.38.0-r9' 'ssl_client>=1.38.0-r9' \
    && apk add --no-cache \
        ca-certificates \
        gettext-envsubst \
        openssl \
        pcre2 \
        tzdata \
        zlib

COPY --from=build /rootfs/ /
COPY rootfs/ /

# Only the directories the entrypoint writes to belong to the nginx user;
# the binary and the main configuration stay root-owned and read-only to it.
RUN mkdir -p /var/cache/nginx /var/log/nginx /etc/nginx/certs /etc/nginx/templates \
    && ln -sf /dev/stdout /var/log/nginx/access.log \
    && ln -sf /dev/stderr /var/log/nginx/error.log \
    && chown -R nginx:nginx /var/cache/nginx /etc/nginx/conf.d /etc/nginx/certs \
    && chmod 0755 /docker-entrypoint.sh /docker-entrypoint.d/*.sh

EXPOSE 80/tcp 443/tcp 443/udp

STOPSIGNAL SIGQUIT

USER 101:101

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD ["wget", "-q", "-O", "/dev/null", "http://127.0.0.1:8080/healthz"]

ENTRYPOINT ["/docker-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
