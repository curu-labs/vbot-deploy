# Persistent Machine Provisioner Daemon (`ghcr.io/curu-labs/vbot-provisionerd`)
ARG VBOT_REPO=https://github.com/curu-labs/vbot.git
ARG VBOT_REF=main

FROM alpine/git:2.47.2 AS source
ARG VBOT_REPO
ARG VBOT_REF
WORKDIR /src
RUN git clone --depth 1 --branch "${VBOT_REF}" "${VBOT_REPO}" .

FROM golang:1.26-alpine AS go-build
WORKDIR /src/cloud
COPY --from=source /src/cloud ./
RUN CGO_ENABLED=0 go build -o /out/provisionerd ./cmd/provisionerd

FROM docker:27-cli
COPY --from=go-build /out/provisionerd /usr/local/bin/provisionerd
ENTRYPOINT ["provisionerd"]
