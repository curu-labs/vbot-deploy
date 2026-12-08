# Pure-Go Stateless Office Control Plane (`ghcr.io/curu-labs/vbot-controld`)
# Decoupled from Desktop frontend (`curu-labs/vbot-app`); bundles declarative `vbot-hub/mcp` catalog.
ARG VBOT_CONTROLD_REPO=https://github.com/curu-labs/vbot-controld.git
ARG VBOT_CONTROLD_REF=main
ARG VBOT_HUB_REPO=https://github.com/curu-labs/vbot-hub.git
ARG VBOT_HUB_REF=main

FROM alpine/git:2.47.2 AS source
ARG VBOT_CONTROLD_REPO
ARG VBOT_CONTROLD_REF
ARG VBOT_HUB_REPO
ARG VBOT_HUB_REF
RUN git clone --depth 1 --branch "${VBOT_CONTROLD_REF}" "${VBOT_CONTROLD_REPO}" /src/controld && \
    git clone --depth 1 --branch "${VBOT_HUB_REF}" "${VBOT_HUB_REPO}" /src/hub

FROM golang:1.26-alpine AS go-build
WORKDIR /src/controld
COPY --from=source /src/controld ./
RUN CGO_ENABLED=0 go build -o /out/bot-controld ./cmd/bot-controld

FROM alpine:3.20
RUN apk add --no-cache ca-certificates
COPY --from=go-build /out/bot-controld /usr/local/bin/bot-controld
COPY --from=source /src/hub/mcp /usr/share/vbot/hub/mcp
ENV VBOT_HUB_MCP_DIR=/usr/share/vbot/hub/mcp
ENTRYPOINT ["bot-controld"]
