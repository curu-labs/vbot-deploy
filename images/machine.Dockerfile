# Persistent Per-User Office Cloud Machine Image (`ghcr.io/curu-labs/vbot-runner`)
# Consumes the published static `vbot-runner` binary (+ sha256 verification) from
# `curu-labs/agent-core` Releases and builds
# `sandboxd` from `curu-labs/vbot-controld`.
# Keep VBOT_RUNNER_VERSION aligned with versions.yaml, vbot-controld CI, and vbot-app/crates/Cargo.toml.
ARG VBOT_RUNNER_VERSION=v0.4.0
ARG VBOT_RUNNER_DOWNLOAD_BASE=https://github.com/curu-labs/agent-core/releases/download
ARG VBOT_CONTROLD_REPO=https://github.com/curu-labs/vbot-controld.git
ARG VBOT_CONTROLD_REF=main
ARG MACHINE_PAYLOAD=release
ARG MACHINE_BASE=debian:bookworm-slim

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
    curl -fsSL --retry 3 -o /out/agent-core.LICENSE "https://raw.githubusercontent.com/curu-labs/agent-core/${VBOT_RUNNER_VERSION}/LICENSE"; \
    grep -q '^MIT License' /out/agent-core.LICENSE; \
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
RUN grep -q '^Required Notice:' LICENSE && \
    CGO_ENABLED=0 GOOS="${TARGETOS}" GOARCH="${TARGETARCH}" go build -trimpath -buildvcs=false -ldflags="-s -w" -o /out/sandboxd ./cmd/sandboxd

FROM scratch AS payload-release
COPY --from=runner-artifact /out/vbot-runner /vbot-runner
COPY --from=runner-artifact /out/agent-core.LICENSE /agent-core.LICENSE
COPY --from=sandboxd-builder /out/sandboxd /sandboxd
COPY --from=controld-source /src/controld/LICENSE /vbot-controld.LICENSE

# Local builds stage only the two executables and their complete licenses.
FROM scratch AS payload-local
COPY vbot-runner sandboxd agent-core.LICENSE vbot-controld.LICENSE /

FROM payload-${MACHINE_PAYLOAD} AS payload
FROM ${MACHINE_BASE}
ARG VBOT_RUNNER_VERSION
LABEL io.curu-labs.vbot-runner.version="${VBOT_RUNNER_VERSION}"
RUN apt-get -o Acquire::Retries=3 update && apt-get -o Acquire::Retries=3 install -y --no-install-recommends \
    ca-certificates curl git jq ripgrep python3 bash \
    chromium tigervnc-standalone-server xfwm4 websockify novnc \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 1000 -s /bin/bash box \
    && mkdir -p /workspace && chown box:box /workspace

LABEL org.opencontainers.image.source="https://github.com/curu-labs/vbot-deploy" \
      org.opencontainers.image.licenses="MIT AND PolyForm-Noncommercial-1.0.0"
COPY --from=payload --chmod=0755 /vbot-runner /sandboxd /usr/local/bin/
COPY --from=payload --chmod=0644 /agent-core.LICENSE /usr/share/licenses/vbot/agent-core/LICENSE
COPY --from=payload --chmod=0644 /vbot-controld.LICENSE /usr/share/licenses/vbot/vbot-controld/LICENSE

COPY --chmod=0755 <<'SCRIPT' /usr/local/bin/machine-entrypoint
#!/bin/bash
set -eu
# Kubernetes supplies Runner arguments. The Docker driver uses environment variables.
if [ "$#" -eq 0 ]; then
  set -- --connect "$VCODER_CONTROL_WS" --runner-id "$VCODER_RUNNER_ID" --workspace /workspace --mode vm
  if [ -n "${VCODER_DEVICE_TOKEN:-}" ]; then
    set -- "$@" --token "$VCODER_DEVICE_TOKEN"
  fi
fi
# Keep device credentials out of the environment inherited by desktop processes.
unset VCODER_DEVICE_TOKEN VCODER_RUNNER_TOKEN
Xvnc :10 -rfbport 5910 -geometry 1280x800 -SecurityTypes None -localhost yes >/tmp/xvnc.log 2>&1 &
xfwm4 >/tmp/xfwm4.log 2>&1 &
websockify --web=/usr/share/novnc 127.0.0.1:6080 127.0.0.1:5910 >/tmp/novnc.log 2>&1 &
sandboxd -addr 127.0.0.1:9330 -workspace /workspace -display :10 >/tmp/sandboxd.log 2>&1 &
exec vbot-runner "$@"
SCRIPT

USER box
WORKDIR /workspace
ENV HOME=/home/box \
    DISPLAY=:10 \
    VBOT_AUTO_CHROMIUM=1

ENTRYPOINT ["/usr/local/bin/machine-entrypoint"]
