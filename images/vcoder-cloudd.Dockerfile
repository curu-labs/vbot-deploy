# VCoder Cloud SWE Control Plane (`ghcr.io/curu-labs/vcoder-cloudd`)
# Pure Go SWE Control Plane & K8s Coder Workspace Headless vcoder CLI Orchestrator.
ARG VCODER_CLOUD_REPO=https://github.com/curu-labs/vcoder-cloud.git
ARG VCODER_CLOUD_REF=main

FROM alpine/git:2.47.2 AS source
ARG VCODER_CLOUD_REPO
ARG VCODER_CLOUD_REF
WORKDIR /src
RUN git clone --depth 1 --branch "${VCODER_CLOUD_REF}" "${VCODER_CLOUD_REPO}" .

FROM golang:1.26-alpine AS go-build
WORKDIR /src
COPY --from=source /src/go.mod /src/go.sum ./
COPY --from=source /src/cmd ./cmd
COPY --from=source /src/internal ./internal
RUN CGO_ENABLED=0 go build -o /out/vcoder-cloudd ./cmd/vcoder-cloudd

FROM alpine:3.20
RUN apk add --no-cache ca-certificates
COPY --from=go-build /out/vcoder-cloudd /usr/local/bin/vcoder-cloudd
EXPOSE 8788
ENTRYPOINT ["vcoder-cloudd"]
