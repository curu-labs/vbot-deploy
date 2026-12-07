# Stateless Control Plane + Embedded Web Workbench (`ghcr.io/curu-labs/vbot-controld`)
ARG VBOT_REPO=https://github.com/curu-labs/vbot.git
ARG VBOT_REF=main

FROM alpine/git:2.47.2 AS source
ARG VBOT_REPO
ARG VBOT_REF
WORKDIR /src
RUN git clone --depth 1 --branch "${VBOT_REF}" "${VBOT_REPO}" .

FROM node:22-alpine AS web-build
RUN corepack enable && corepack prepare pnpm@10.22.0 --activate
WORKDIR /repo
COPY --from=source /src/package.json /src/pnpm-lock.yaml /src/pnpm-workspace.yaml /src/tsconfig.webview.base.json ./
COPY --from=source /src/scripts ./scripts
COPY --from=source /src/packages ./packages
COPY --from=source /src/crates ./crates
COPY --from=source /src/apps/desktop-web ./apps/desktop-web
RUN pnpm install --frozen-lockfile && pnpm build

FROM golang:1.26-alpine AS go-build
WORKDIR /src/cloud
COPY --from=source /src/cloud ./
RUN CGO_ENABLED=0 go build -o /out/bot-controld ./cmd/bot-controld

FROM alpine:3.20
RUN apk add --no-cache ca-certificates
COPY --from=go-build /out/bot-controld /usr/local/bin/bot-controld
COPY --from=web-build /repo/apps/desktop-web/dist /usr/share/vbot/web
ENTRYPOINT ["bot-controld"]
