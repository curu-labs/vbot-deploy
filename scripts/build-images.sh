#!/usr/bin/env bash
# Use sibling working trees, build locally, never push. Defaults to the internal catalog.
# Example: PUBLIC_RELEASE=1 TAG=0.1.0-arm64 ARCH=arm64 ./scripts/build-images.sh
set -euo pipefail
umask 022

deploy="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
workspace="${WORKSPACE_ROOT:-$(dirname "$deploy")}"
workspace="$(cd "$workspace" && pwd)"
prefix="${IMAGE_PREFIX:-vbot}"
tag="${TAG:-dev}"
arch="${ARCH:-amd64}"
public="${PUBLIC_RELEASE:-0}"
case "$arch" in amd64|arm64) ;; *) echo 'ARCH must be amd64 or arm64' >&2; exit 2;; esac
case "$public" in 0|1) ;; *) echo 'PUBLIC_RELEASE must be 0 or 1' >&2; exit 2;; esac
version="${tag%-"$arch"}"
app="$workspace/vbot-app"
hub="$workspace/vbot-hub"
stage="$(mktemp -d "${TMPDIR:-/tmp}/vbot-images.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
control="$stage/controld"
init="$stage/hub"
catalog="$stage/catalog"
mkdir -p "$control/licenses"/{vbot-controld,vbot-app,go} "$init/licenses"/{vbot-hub,vbot-deploy,go}
mkdir -p "$catalog"/{bots,skills,mcp/icons,schema,scripts}

# Validate the reviewed catalog before applying any release-specific changes.
# Only catalogued files and their icons are candidates for the image.
node "$hub/scripts/validate.mjs" --check
node --input-type=module - "$hub" "$catalog" "$public" <<'JS'
import {copyFileSync, readFileSync, realpathSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
const [source, dest, release] = process.argv.slice(2);
const root = realpathSync(source);
function stage(path) {
  const file = join(root, path);
  if (realpathSync(file) !== file) throw new Error('Unexpected symlink in Hub catalog');
  copyFileSync(file, join(dest, path));
}
stage('catalog.json');
stage('removed.json');
const data = JSON.parse(readFileSync(join(dest, 'catalog.json'), 'utf8'));
for (const entry of [...data.bots, ...data.skills, ...data.mcp]) {
  if (!/^(?:(?:bots|mcp)\/[a-z0-9-]+\.json|skills\/[a-z0-9-]+\.md)$/.test(entry.path)) throw new Error('Unexpected Hub entry path');
  stage(entry.path);
  if (entry.icon) {
    if (!/^icons\/[a-z0-9-]+\.svg$/.test(entry.icon)) throw new Error('Unexpected Hub icon path');
    stage('mcp/' + entry.icon);
  }
}
if (release === '1') {
  for (const slug of ['jira', 'confluence', 'rancher']) {
    const path = join(dest, 'mcp', slug + '.json');
    const entry = JSON.parse(readFileSync(path, 'utf8'));
    entry.endpoint_url = 'https://' + slug + '.example.org/mcp';
    writeFileSync(path, JSON.stringify(entry, null, 2) + '\n');
  }
}
JS
cp "$hub"/scripts/{validate,question-examples}.mjs "$catalog/scripts/"
cp "$hub"/schema/{botspec,mcp,removed,catalog}.schema.json "$catalog/schema/"
if [[ "$public" == 1 ]]; then node "$catalog/scripts/validate.mjs"; fi
node "$catalog/scripts/validate.mjs" --check
mkdir "$init/hub"
mv "$catalog"/{bots,skills,mcp,catalog.json,removed.json} "$init/hub/"

# Keep required notices in the image, outside the served web root and the init volume.
cp "$workspace/vbot-controld/LICENSE" "$control/licenses/vbot-controld/"
cp "$app/LICENSE" "$control/licenses/vbot-app/"
cp "$hub/LICENSE" "$init/licenses/vbot-hub/"
cp "$deploy/LICENSE" "$init/licenses/vbot-deploy/"
goroot="$(go env GOROOT)"
# Homebrew installs the Go license alongside its libexec directory.
go_license="$goroot/LICENSE"
if [[ ! -f "$go_license" && "$goroot" == */libexec ]]; then go_license="$goroot/../LICENSE"; fi
cp "$go_license" "$control/licenses/go/"
cp "$control/licenses/go/LICENSE" "$init/licenses/go/"
cat > "$init/licenses/THIRD_PARTY_NOTICES.txt" <<'NOTICE'
VBot Hub content is distributed with its MIT license in vbot-hub/LICENSE.
The init program is distributed with vbot-deploy/LICENSE and includes the Go
runtime, whose license is in go/LICENSE.

The integration names and icons in mcp/icons identify Confluence, Feishu,
Gitea, GitHub, Jira, Plane, Postman and Rancher. Their respective owners
retain the rights to their names and logos. Inclusion does not imply
sponsorship or endorsement. See the corresponding vendor's brand guidelines.
NOTICE

# Compile the checked-out production code, without development SSO, VCS metadata
# or host paths. Include licenses for Go modules actually linked by the service.
(
  export GOOS=linux GOARCH="$arch" CGO_ENABLED=0 GOWORK=off
  cd "$workspace/vbot-controld"
  go build -mod=readonly -trimpath -buildvcs=false -tags timetzdata -ldflags='-s -w' -o "$control/controld" ./cmd/controld
  go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$init/hub-init" "$deploy/images/hub-init/main.go"
  go list -mod=readonly -tags timetzdata -deps -f '{{if and .Module (not .Module.Main)}}{{.Module.Path}}@{{.Module.Version}} {{.Module.Dir}}{{end}}' ./cmd/controld |
    sort -u | while read -r module dir; do
      [[ -n "$module" ]] || continue
      dest="$control/licenses/go/$module"
      mkdir -p "$dest"
      cp "$dir"/LICENSE* "$dest/"
    done
)

# Resolve admin deep links from the origin root. Public builds skip local Vite
# environment and unbundled public files, and collect bundled package notices.
if [[ ! -x "$app/apps/desktop-web/node_modules/.bin/vite" ]]; then
  pnpm -C "$app" install --frozen-lockfile
fi
unset VBOT_LIVE_RELOAD
if [[ "$public" == 1 ]]; then
  (
    cd "$app/apps/desktop-web"
    pnpm typecheck
    node --input-type=module - "$control/web" <<'JS'
import {build} from 'vite';
for (const key of Object.keys(process.env)) if (key.startsWith('VITE_')) delete process.env[key];
await build({
  base: '/', envFile: false, publicDir: false, logLevel: 'warn',
  build: {outDir: process.argv[2], emptyOutDir: true, license: {fileName: 'THIRD_PARTY_NOTICES.md'}},
});
JS
  )
  mv "$control/web/THIRD_PARTY_NOTICES.md" "$control/licenses/vbot-app/"
  node --input-type=module - "$control/web" <<'JS'
import {readdirSync} from 'node:fs';
import {relative as relativePath} from 'node:path';
for (const entry of readdirSync(process.argv[2], {recursive: true, withFileTypes: true})) {
  const relative = relativePath(process.argv[2], entry.parentPath);
  if (entry.isDirectory() && !relative && entry.name === 'assets') continue;
  if (entry.isFile() && !relative && /^index\.(html|js|css|png|svg)$/.test(entry.name)) continue;
  if (entry.isFile() && relative === 'assets' && /^[\w.-]+\.js$/.test(entry.name)) continue;
  throw new Error('Unexpected file in public web build: ' + entry.name);
}
JS
else
  pnpm -C "$app/apps/desktop-web" run build --base / --outDir "$control/web"
fi
grep -q 'src="/index.js"' "$control/web/index.html"
grep -q 'href="/index.css"' "$control/web/index.html"

# Every file is root-owned in the images and readable by the unprivileged user.
# Only the staged binary, runtime assets, and licenses enter each build context.
find "$control" "$init" -type f -exec chmod 0444 {} +
docker build --platform "linux/$arch" --load --build-arg "VERSION=$version" \
  --build-arg "CA_IMAGE=${CA_IMAGE:-golang:1.26-bookworm}" \
  -f "$deploy/images/controld-local.Dockerfile" -t "${prefix%/}/controld:$tag" "$control"
docker build --platform "linux/$arch" --load --build-arg "VERSION=$version" \
  -f "$deploy/images/hub.Dockerfile" -t "${prefix%/}/hub:$tag" "$init"
printf 'Built %s/controld:%s and %s/hub:%s (linux/%s)\n' "${prefix%/}" "$tag" "${prefix%/}" "$tag" "$arch"
