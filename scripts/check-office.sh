#!/usr/bin/env bash
# Validate the internal, login-disabled rollout via a localhost port forward.
set -euo pipefail
base="http://127.0.0.1:${1:?specify the local port}"
get() { curl -q --noproxy '*' -fsS --max-time 8 "$base/$1"; }
get healthz | jq -e '.status == "ok"' >/dev/null
get auth/config | jq -e '
  .auth_required == true and .sandbox_pool_ready == true and
  .sso_enabled == false and .dev_login_enabled == false and
  .local_login_enabled == false and .refresh_enabled == false' >/dev/null
for path in admin admin/machines; do
  get "$path" | grep -q 'src="/index.js"'
done
for path in index.js index.css; do
  curl -q --noproxy '*' -fsS --max-time 10 -o /dev/null "$base/$path"
done
for path in auth/local/login api/auth/login auth/token/exchange auth/refresh; do
  status="$(curl -q --noproxy '*' -sS -o /dev/null -w '%{http_code}' --max-time 8 -d '{}' "$base/$path")"
  [[ "$status" == 404 ]] || { echo "Unexpected login response $status on $path" >&2; exit 1; }
done
curl -q --noproxy '*' -fsS --max-time 8 -H 'Content-Type: application/json' \
  --data '{"jsonrpc":"2.0","id":1,"method":"admin.machines.list","params":{}}' \
  "$base/rpc" | jq -e '.error.code == -32001' >/dev/null
echo 'Health, admin assets, sandbox configuration, disabled login and anonymous access checks passed.'
