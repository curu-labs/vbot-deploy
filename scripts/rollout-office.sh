#!/usr/bin/env bash
# Deploy from a verified private registry. No registry login, publication, or
# credentials are performed here. The database is managed independently.
set -euo pipefail
context="${1:?supply the target kubectl context}"
: "${IMAGE_PREFIX:?set the private registry and project path}"
: "${TAG:?set a unique, published image tag}"
if [[ ! "$IMAGE_PREFIX" =~ ^[a-z0-9.-]+(:[0-9]+)?/[a-z0-9._/-]+$ || ! "$TAG" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ || "$TAG" == latest || "$TAG" == dev ]]; then
  echo 'Specify a private image prefix and an immutable release tag.' >&2
  exit 2
fi
deploy="$(cd "$(dirname "$0")/.." && pwd)"
ctl=(kubectl --context "$context")
for ns in vbot-system vbot-sandboxes; do
  kind="$("${ctl[@]}" -n "$ns" get secret vbot-pull -o jsonpath='{.type}')"
  [[ "$kind" == kubernetes.io/dockerconfigjson ]] || { echo "$ns/vbot-pull needs read-only Docker registry credentials" >&2; exit 1; }
done
"${ctl[@]}" -n vbot-system get secret vbot-controld-secrets vbot.vbot-db.credentials.postgresql.acid.zalan.do -o name
"${ctl[@]}" -n vbot-system wait --for=jsonpath='{.status.PostgresClusterStatus}'=Running postgresqls.acid.zalan.do/vbot-db --timeout=5m
"${ctl[@]}" -n vbot-sandboxes get networkpolicy/vbot-sandbox-isolation rolebinding/vbot-machine-manager -o name
helm_args=(template vbot "$deploy/k8s/office/chart" -n vbot-system)
if [[ -n "${VALUES_FILE:-}" ]]; then helm_args+=(-f "$VALUES_FILE"); fi
render() {
  helm "${helm_args[@]}" --set-string "images.prefix=$IMAGE_PREFIX" --set-string "images.tag=$TAG"
}
render | "${ctl[@]}" apply --server-side --dry-run=server -f -
render | "${ctl[@]}" apply --server-side -f -
"${ctl[@]}" -n vbot-system rollout status deployment/vbot-controld --timeout=5m
"${ctl[@]}" -n vbot-system get endpointslices -l kubernetes.io/service-name=vbot-controld
