# Persistent Per-User Cloud Machine Image (`ghcr.io/curu-labs/vbot-runner`)
# Includes `vcoder-runner`, `vm-browserd`, and on-demand Xvnc/xfwm4/noVNC/Chromium.
ARG VBOT_REPO=https://github.com/curu-labs/vbot.git
ARG VBOT_REF=main

FROM alpine/git:2.47.2 AS source
ARG VBOT_REPO
ARG VBOT_REF
WORKDIR /src
RUN git clone --depth 1 --branch "${VBOT_REF}" "${VBOT_REPO}" .

FROM rust:1.93-bookworm AS runner-builder
WORKDIR /src
COPY --from=source /src/specs ./specs
COPY --from=source /src/crates ./crates
RUN cargo build --release --locked --manifest-path crates/Cargo.toml -p vcoder-runner

FROM golang:1.26-bookworm AS browserd-builder
WORKDIR /src/cloud
COPY --from=source /src/cloud ./
RUN CGO_ENABLED=0 go build -o /out/vm-browserd ./cmd/vm-browserd

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl git jq ripgrep python3 bash \
    chromium tigervnc-standalone-server xfwm4 websockify novnc \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m -u 1000 -s /bin/bash box \
    && mkdir -p /workspace && chown box:box /workspace

COPY --from=runner-builder /src/crates/target/release/vcoder-runner /usr/local/bin/vcoder-runner
COPY --from=browserd-builder /out/vm-browserd /usr/local/bin/vm-browserd

USER box
WORKDIR /workspace
ENV HOME=/home/box \
    DISPLAY=:10 \
    VBOT_AUTO_CHROMIUM=1

ENTRYPOINT ["/bin/bash", "-lc", "Xvnc :10 -rfbport 5910 -geometry 1280x800 -SecurityTypes None -localhost yes >/tmp/xvnc.log 2>&1 & xfwm4 >/tmp/xfwm4.log 2>&1 & websockify --web=/usr/share/novnc 127.0.0.1:6080 127.0.0.1:5910 >/tmp/novnc.log 2>&1 & vm-browserd -addr 127.0.0.1:9330 -workspace /workspace -display :10 >/tmp/browserd.log 2>&1 & exec vcoder-runner --connect \"${VCODER_CONTROL_WS}\" --runner-id \"${VCODER_RUNNER_ID}\" --workspace /workspace --mode vm ${VCODER_DEVICE_TOKEN:+--token \"${VCODER_DEVICE_TOKEN}\"}" ]
