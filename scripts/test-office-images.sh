#!/usr/bin/env bash
# Local Docker only, no cluster access or external database required.
set -euo pipefail
prefix="${1:?specify the image prefix}/vbot"
tag="${2:?specify the version}"
name="vbot-smoke-$(openssl rand -hex 6)"
tmp=$(mktemp -d)
cleanup() {
  docker rm -f "$name" >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
mkdir "$tmp/hub" "$tmp/data"
chmod 0755 "$tmp/hub"
chmod 0777 "$tmp/data"
export VBOT_JWT_SECRET VBOT_VAULT_KEY VBOT_INTERNAL_SECRET VBOT_OIDC_STATE_SECRET
VBOT_JWT_SECRET=$(openssl rand -hex 32)
VBOT_VAULT_KEY=$(openssl rand -hex 32)
VBOT_INTERNAL_SECRET=$(openssl rand -hex 32)
VBOT_OIDC_STATE_SECRET=$(openssl rand -hex 32)
# Keep the nested catalog directories owned by the runner on Linux bind mounts.
# The control plane still reads the result as the production UID, read-only.
docker run --network none --rm --read-only --user "$(id -u):$(id -g)" \
  -v "$tmp/hub:/var/lib/vbot/hub" "$prefix-hub:$tag"
docker run -d --name "$name" --network none --cap-drop ALL --read-only --tmpfs /tmp \
  -v "$tmp/hub:/var/lib/vbot/hub:ro" -v "$tmp/data:/var/lib/vbot/data" \
  -e VBOT_JWT_SECRET -e VBOT_VAULT_KEY -e VBOT_INTERNAL_SECRET -e VBOT_OIDC_STATE_SECRET \
  -e VBOT_DISABLE_LOCAL_LOGIN=true -e VBOT_DB_PATH=/var/lib/vbot/data/controld.sqlite \
  "$prefix-controld:$tag" -addr=:8787 -hub-dir=/var/lib/vbot/hub/current -sandbox-driver=none
docker run --rm --network "container:$name" --entrypoint /bin/bash "$prefix-machine:$tag" -ec '
  set -o pipefail
  base=http://127.0.0.1:8787
  curl --retry 10 --retry-delay 1 --retry-connrefused -fsS "$base/healthz" | jq -e ".status == \"ok\""
  curl -fsS "$base/auth/config" | jq -e ".auth_required and (.sso_enabled or .dev_login_enabled or .local_login_enabled or .sandbox_pool_ready | not)"
  curl -fsS "$base/admin/machines" | grep -F "src=\"/index.js\""
  curl -fsS "$base/index.js" -o /dev/null
  curl -fsS "$base/index.css" -o /dev/null
  test -x /usr/local/bin/sandboxd
  vbot-runner --help >/dev/null
'
test -s "$tmp/data/controld.sqlite"
