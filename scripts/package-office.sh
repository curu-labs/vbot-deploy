#!/usr/bin/env bash
# Export only reviewed application content. The release job adds the public
# base images and packages exactly these payloads for both architectures.
set -euo pipefail
out="${1:?specify an empty output directory}"
mkdir -p "$out"
out=$(cd "$out" && pwd)
cd "$(dirname "$0")/.."
version=$(awk '$1=="version:" {print $2}' charts/vbot/Chart.yaml)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
test -z "$(ls -A "$out")" || { echo 'Output directory must be empty' >&2; exit 1; }
stage=$(mktemp -d)
cid=''
cleanup() {
  if [[ -n "$cid" ]]; then docker rm "$cid" >/dev/null; fi
  rm -rf "$stage"
}
trap cleanup EXIT
open_image() {
  local ref="vbot/$1:$version-$arch"
  [[ "$(docker image inspect "$ref" --format '{{.Os}}/{{.Architecture}}')" == "linux/$arch" ]]
  cid=$(docker create --network none --platform "linux/$arch" "$ref")
}
close_image() {
  docker rm "$cid" >/dev/null
  cid=''
}
for arch in amd64 arm64; do
  dst="$stage/$arch"
  mkdir -p "$dst"/{controld,hub,machine}
  open_image controld
  docker cp "$cid:/usr/local/bin/controld" "$dst/controld/"
  docker cp "$cid:/opt/vbot/web" "$dst/controld/"
  docker cp "$cid:/usr/share/licenses/vbot" "$dst/controld/licenses"
  close_image
  open_image hub
  docker cp "$cid:/usr/local/bin/hub-init" "$dst/hub/"
  docker cp "$cid:/opt/vbot/hub" "$dst/hub/"
  docker cp "$cid:/usr/share/licenses/vbot" "$dst/hub/licenses"
  close_image
  open_image machine
  docker cp "$cid:/usr/local/bin/sandboxd" "$dst/machine/"
  docker cp "$cid:/usr/local/bin/vbot-runner" "$dst/machine/"
  for project in agent-core vbot-controld; do
    docker cp "$cid:/usr/share/licenses/vbot/$project/LICENSE" "$dst/machine/$project.LICENSE"
  done
  close_image
  test -z "$(find "$dst" ! -type d ! -type f -print -quit)"
  test -z "$(find "$dst" \( -name '.env*' -o -name '*.key' -o -name '*.pem' -o -name '*.map' \) -print -quit)"
  grep -q 'src="/index.js"' "$dst/controld/web/index.html"
  grep -q 'Required Notice:' "$dst/machine/vbot-controld.LICENSE"
  grep -q 'Required Notice:' "$dst/controld/licenses/vbot-controld/LICENSE"
  for slug in jira confluence rancher; do
    grep -Fq "https://$slug.example.org/mcp" "$dst/hub/hub/mcp/$slug.json" || {
      echo 'Use PUBLIC_RELEASE=1 to build the public catalog' >&2
      exit 1
    }
  done
  # Exclude local owners, mtimes and macOS extended attributes from public archives.
  python3 - "$dst" "$out/vbot-runtime-$version-linux-$arch.tar.gz" <<'PY'
import gzip, pathlib, sys, tarfile
root = pathlib.Path(sys.argv[1])
with open(sys.argv[2], 'xb') as output, gzip.GzipFile(filename='', fileobj=output, mode='wb', mtime=0) as gz:
    with tarfile.open(fileobj=gz, mode='w|') as dst:
        for path in sorted(root.rglob('*')):
            item = dst.gettarinfo(str(path), arcname=str(path.relative_to(root)))
            item.uid = item.gid = item.mtime = 0
            item.uname = item.gname = ''
            item.pax_headers.clear()
            if item.isdir():
                item.mode = 0o755
                dst.addfile(item)
            elif item.isfile():
                with path.open('rb') as f:
                    dst.addfile(item, f)
            else:
                raise ValueError('unexpected file type')
PY
done
helm package charts/vbot -d "$out"
(cd "$out" && shasum -a 256 vbot-*.tgz vbot-*.tar.gz > SHA256SUMS)
