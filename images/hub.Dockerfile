# The init container seeds a fresh emptyDir shared with the control plane.
FROM scratch
ARG VERSION=dev
LABEL org.opencontainers.image.source="https://github.com/curu-labs/vbot-deploy" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="${VERSION}"
COPY --chmod=0555 hub-init /usr/local/bin/hub-init
COPY hub/ /opt/vbot/hub/
COPY licenses/ /usr/share/licenses/vbot/
USER 65532:65532
ENTRYPOINT ["/usr/local/bin/hub-init"]
CMD ["/var/lib/vbot/hub/current"]
