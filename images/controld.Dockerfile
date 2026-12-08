# Pure-Go Stateless Office Control Plane (`ghcr.io/curu-labs/vbot-controld`)
# Decoupled from Desktop frontend (`curu-labs/vbot-app`) and declarative `curu-labs/vbot-hub` assets
# (bots/, skills/, mcp/ are mounted/synced externally at runtime via `VBOT_HUB_DIR` for zero-rebuild hot updates).
ARG VBOT_CONTROLD_REPO=https://github.com/curu-labs/vbot-controld.git
ARG VBOT_CONTROLD_REF=main

FROM alpine/git:2.47.2 AS source
ARG VBOT_CONTROLD_REPO
ARG VBOT_CONTROLD_REF
RUN git clone --depth 1 --branch "${VBOT_CONTROLD_REF}" "${VBOT_CONTROLD_REPO}" /src/controld

FROM golang:1.26-alpine AS go-build
WORKDIR /src/controld
COPY --from=source /src/controld ./
RUN CGO_ENABLED=0 go build -o /out/bot-controld ./cmd/bot-controld

FROM alpine:3.20
RUN apk add --no-cache ca-certificates
COPY --from=go-build /out/bot-controld /usr/local/bin/bot-controld
ENTRYPOINT ["bot-controld"]
