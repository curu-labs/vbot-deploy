# Only the architecture-independent public CA bundle comes from this image.
# The local build script supplies the production Go binary and browser assets.
ARG CA_IMAGE=golang:1.26-bookworm
FROM --platform=$BUILDPLATFORM ${CA_IMAGE} AS trust

FROM scratch
ARG VERSION=dev
LABEL org.opencontainers.image.source="https://github.com/curu-labs/vbot-deploy" \
      org.opencontainers.image.licenses="PolyForm-Noncommercial-1.0.0 AND MIT" \
      org.opencontainers.image.version="${VERSION}"
COPY --from=trust /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --chmod=0555 controld /usr/local/bin/controld
COPY web/ /opt/vbot/web/
COPY licenses/ /usr/share/licenses/vbot/
ENV VBOT_WEB_DIST=/opt/vbot/web
USER 65532:65532
EXPOSE 8787
ENTRYPOINT ["/usr/local/bin/controld"]
