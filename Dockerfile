# Coolify worker image. The Rust sources in this fork match upstream v0.2.0,
# so the image uses that release binary instead of compiling on the VPS.
# Ubuntu 24.04 has glibc 2.39, which the v0.2.0 release binary requires.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl jq python3 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

ARG TOOLKIT_VERSION=v0.2.0
ARG TARGETARCH
RUN set -eux; \
    case "$TARGETARCH" in \
      amd64) rust_target=x86_64-unknown-linux-gnu ;; \
      arm64) rust_target=aarch64-unknown-linux-gnu ;; \
      *) echo "unsupported architecture: $TARGETARCH" >&2; exit 1 ;; \
    esac; \
    name="polymarket-toolkits-${TOOLKIT_VERSION}-${rust_target}"; \
    base="https://github.com/tarpboi/Prediction-Markets-Trading-Bot-Toolkits/releases/download/${TOOLKIT_VERSION}"; \
    curl -fsSL -o "${name}.tar.gz" "${base}/${name}.tar.gz"; \
    curl -fsSL -o "${name}.tar.gz.sha256" "${base}/${name}.tar.gz.sha256"; \
    sha256sum -c "${name}.tar.gz.sha256"; \
    tar -xzf "${name}.tar.gz"; \
    install -m 0755 "${name}/polymarket-toolkits" /usr/local/bin/polymarket-toolkits; \
    rm -rf "${name}" "${name}.tar.gz" "${name}.tar.gz.sha256"

COPY config.json /app/config.json
COPY docker/entrypoint.sh /app/entrypoint.sh
RUN chmod 0755 /app/entrypoint.sh

ENV PM_VENUE=predict_fun \
    PM_BOTS=copy-trading,btc-arb \
    RUST_LOG=polymarket_toolkits=info,info

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8080/ || exit 1

ENTRYPOINT ["/app/entrypoint.sh"]
