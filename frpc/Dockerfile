ARG BUILD_FROM
FROM ${BUILD_FROM}

ARG BUILD_ARCH
ARG FRP_VERSION
ARG CADDY_VERSION

RUN set -eux; \
    case "${BUILD_ARCH}" in \
        amd64)   frp_arch="amd64" ;; \
        aarch64) frp_arch="arm64" ;; \
        armv7)   frp_arch="arm_hf" ;; \
        armhf)   frp_arch="arm" ;; \
        *) echo "unsupported architecture: ${BUILD_ARCH}" >&2; exit 1 ;; \
    esac; \
    pkg="frp_${FRP_VERSION}_linux_${frp_arch}"; \
    base="https://github.com/fatedier/frp/releases/download/v${FRP_VERSION}"; \
    curl -fsSL -o /tmp/frp.tar.gz "${base}/${pkg}.tar.gz"; \
    curl -fsSL -o /tmp/checksums.txt "${base}/frp_sha256_checksums.txt"; \
    expected="$(grep -E "[[:space:]]${pkg}\.tar\.gz$" /tmp/checksums.txt | cut -d' ' -f1)"; \
    test -n "${expected}"; \
    echo "${expected}  /tmp/frp.tar.gz" | sha256sum -c -; \
    tar xzf /tmp/frp.tar.gz -C /tmp; \
    install -m 0755 "/tmp/${pkg}/frpc" /usr/local/bin/frpc; \
    rm -rf /tmp/frp.tar.gz /tmp/checksums.txt "/tmp/${pkg}"; \
    frpc --version

RUN set -eux; \
    case "${BUILD_ARCH}" in \
        amd64)   caddy_arch="amd64" ;; \
        aarch64) caddy_arch="arm64" ;; \
        armv7)   caddy_arch="armv7" ;; \
        armhf)   caddy_arch="armv6" ;; \
        *) echo "unsupported architecture: ${BUILD_ARCH}" >&2; exit 1 ;; \
    esac; \
    pkg="caddy_${CADDY_VERSION}_linux_${caddy_arch}.tar.gz"; \
    base="https://github.com/caddyserver/caddy/releases/download/v${CADDY_VERSION}"; \
    curl -fsSL -o /tmp/caddy.tar.gz "${base}/${pkg}"; \
    curl -fsSL -o /tmp/checksums.txt "${base}/caddy_${CADDY_VERSION}_checksums.txt"; \
    expected="$(grep -E "[[:space:]]${pkg}$" /tmp/checksums.txt | cut -d' ' -f1)"; \
    test -n "${expected}"; \
    echo "${expected}  /tmp/caddy.tar.gz" | sha512sum -c -; \
    tar xzf /tmp/caddy.tar.gz -C /usr/local/bin caddy; \
    rm -f /tmp/caddy.tar.gz /tmp/checksums.txt; \
    caddy version

COPY run.sh /run.sh
RUN chmod a+x /run.sh

CMD ["/run.sh"]
