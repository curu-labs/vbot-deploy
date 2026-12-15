#!/usr/bin/env bash
# Build the checked-out sandboxd with the pinned, checksummed Linux Runner.
set -euo pipefail
umask 022
deploy="$(cd "$(dirname "$0")/.." && pwd)"
src="$(cd "${CONTROLD_DIR:-$deploy/../vbot-controld}" && pwd)"
runner="${AGENT_CORE_DIR:-$deploy/../agent-core}"
if [[ -d "$runner" ]]; then runner="$(cd "$runner" && pwd)"; fi
arch="${ARCH:-amd64}"
case "$arch" in amd64|arm64) ;; *) echo 'ARCH must be amd64 or arm64' >&2; exit 2;; esac
version="$(awk '/^  vbot_runner:/ {runner=1} runner && /tag:/ {print $2; exit}' "$deploy/versions.yaml")"
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([.-][a-zA-Z0-9.-]+)?$ ]] || exit 2
artifact="vbot-runner-$version-linux-$arch"
base="${VBOT_RUNNER_DOWNLOAD_BASE:-https://github.com/curu-labs/agent-core/releases/download}/$version"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/context"
cd "$tmp"
curl -q -fsSL --retry 3 --max-time 180 "$base/$artifact" -o "$artifact"
curl -q -fsSL --retry 3 --max-time 60 "$base/$artifact.sha256" -o "$artifact.sha256"
expected="$(awk 'NR==1 {print $1}' "$artifact.sha256")"
[[ "$expected" =~ ^[a-fA-F0-9]{64}$ ]] || exit 1
printf '%s  %s\n' "$expected" "$artifact" | shasum -a 256 -c -
install -m 0755 "$artifact" context/vbot-runner
install -m 0644 "$src/LICENSE" context/vbot-controld.LICENSE
grep -q '^Required Notice:' context/vbot-controld.LICENSE
# Use the same tag as the binary even if the working tree is on another release.
if ! git -C "$runner" show "$version:LICENSE" > context/agent-core.LICENSE 2>/dev/null; then
  curl -q -fsSL --retry 3 --max-time 60 "https://raw.githubusercontent.com/curu-labs/agent-core/$version/LICENSE" -o context/agent-core.LICENSE
fi
grep -q '^MIT License' context/agent-core.LICENSE
(cd "$src" && CGO_ENABLED=0 GOOS=linux GOARCH="$arch" go build -mod=readonly -trimpath -buildvcs=false -ldflags="-s -w" -o "$tmp/context/sandboxd" ./cmd/sandboxd)
# BuildKit attestations may record the origin of the local base-image mirror.
docker buildx build --load --provenance=false --sbom=false --platform "linux/$arch" \
  --build-arg MACHINE_PAYLOAD=local --build-arg "VBOT_RUNNER_VERSION=$version" \
  --build-arg "MACHINE_BASE=${MACHINE_BASE:-debian:bookworm-slim}" \
  -t "${IMAGE_PREFIX:-vbot}/machine:${TAG:-dev}" -f "$deploy/images/machine.Dockerfile" context
