# Persistent Per-User Office Cloud Machine Image (`ghcr.io/curu-labs/vbot-runner`)
# Consumes the published static `vbot-runner` binary (+ sha256 verification) from
# `curu-labs/agent-core` Releases (slated to rename to `vbot-runner`) and builds
# `sandboxd` from `curu-labs/vbot-controld`.
# Keep VBOT_RUNNER_VERSION aligned with versions.yaml, vbot-controld CI, and vbot-app/crates/Cargo.toml.
ARG VBOT_RUNNER_VERSION=v0.4.0
ARG VBOT_RUNNER_DOWNLOAD_BASE=https://github.com/curu-labs/agent-core/releases/download
ARG VBOT_CONTROLD_REPO=https://github.com/curu-labs/vbot-controld.git
ARG VBOT_CONTROLD_REF=main

FROM alpine:3.20 AS runner-artifact
ARG TARGETARCH
ARG VBOT_RUNNER_VERSION
ARG VBOT_RUNNER_DOWNLOAD_BASE
RUN apk add --no-cache curl ca-certificates && \
    set -eu; \
    asset="vbot-runner-${VBOT_RUNNER_VERSION}-linux-${TARGETARCH}"; \
    base="${VBOT_RUNNER_DOWNLOAD_BASE}/${VBOT_RUNNER_VERSION}"; \
    mkdir -p /out; \
    curl -fsSL --retry 3 -o "/tmp/${asset}" "${base}/${asset}"; \
    curl -fsSL --retry 3 -o "/tmp/${asset}.sha256" "${base}/${asset}.sha256"; \
    (cd /tmp && sha256sum -c "${asset}.sha256"); \
    install -m 0755 "/tmp/${asset}" /out/vbot-runner

FROM alpine/git:2.47.2 AS controld-source
ARG VBOT_CONTROLD_REPO
ARG VBOT_CONTROLD_REF
RUN git clone --depth 1 --branch "${VBOT_CONTROLD_REF}" "${VBOT_CONTROLD_REPO}" /src/controld

FROM golang:1.26-bookworm AS sandboxd-builder
ARG TARGETOS=linux
ARG TARGETARCH=amd64
WORKDIR /src/controld
COPY --from=controld-source /src/controld ./
RUN CGO_ENABLED=0 GOOS="${TARGETOS}" GOARCH="${TARGETARCH}" go build -trimpath -ldflags="-s -w" -o /out/sandboxd ./cmd/sandboxd

FROM debian:bookworm-slim
ARG VBOT_RUNNER_VERSION
LABEL io.curu-labs.vbot-runner.version="${VBOT_RUNNER_VERSION}"
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git jq ripgrep python3 bash \
    chromium tigervnc-standalone-server xfwm4 websockify novnc \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 1000 -s /bin/bash box \
    && mkdir -p /workspace && chown box:box /workspace

COPY --from=runner-artifact /out/vbot-runner /usr/local/bin/vbot-runner
COPY --from=sandboxd-builder /out/sandboxd /usr/local/bin/sandboxd

USER box
WORKDIR /workspace
ENV HOME=/home/box \
    DISPLAY=:10 \
    VBOT_AUTO_CHROMIUM=1

ENTRYPOINT ["/bin/bash", "-lc", "Xvnc :10 -rfbport 5910 -geometry 1280x800 -SecurityTypes None -localhost yes >/tmp/xvnc.log 2>&1 & xfwm4 >/tmp/xfwm4.log 2>&1 & websockify --web=/usr/share/novnc 127.0.0.1:6080 127.0.0.1:5910 >/tmp/novnc.log 2>&1 & sandboxd -addr 127.0.0.1:9330 -workspace /workspace -display :10 >/tmp/sandboxd.log 2>&1 & if [ $# -gt 0 ]; then exec vbot-runner \"$@\"; else exec vbot-runner --connect \"${VCODER_CONTROL_WS}\" --runner-id \"${VCODER_RUNNER_ID}\" --workspace /workspace --mode vm ${VCODER_DEVICE_TOKEN:+--token \"${VCODER_DEVICE_TOKEN}\"}; fi", "machine-entrypoint"]
