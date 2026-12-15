#!/usr/bin/env bash
# Bootstrap once. Updates and reinstalls must keep the same vault key.
set -euo pipefail
context="${1:?supply the target kubectl context}"
ctl=(kubectl --context "$context" --namespace vbot-system)
name=vbot-controld-secrets
present="$("${ctl[@]}" get secret "$name" --ignore-not-found -o name)"
if [[ -n "$present" ]]; then
  printf 'Keeping existing %s\n' "$present"
  exit 0
fi
# Never pass secret bytes as command arguments or write them to the filesystem.
(
  set +x
  for key in jwt_secret vault_key internal_secret oidc_state_secret; do
    printf '%s=' "$key"
    openssl rand -hex 32
  done
) | "${ctl[@]}" create secret generic "$name" --from-env-file=/dev/stdin
