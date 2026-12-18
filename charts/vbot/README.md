# VBot Helm Chart

Official Helm Chart for deploying VBot's three-tier architecture:
1. **`vbot-controld`** (`ghcr.io/curu-labs/vbot-controld`): Control plane & frontend traffic entry (zero K8s RBAC / no ServiceAccount token).
2. **`vbot-provisionerd`** (`ghcr.io/curu-labs/vbot-provisionerd`, deployed when `sandbox.enabled=true`): Internal ClusterIP sandbox provisioner holding minimal Pod/PVC RBAC in the dedicated sandbox namespace.
3. **`vbot-sandbox`** (`ghcr.io/curu-labs/vbot-sandbox`): Per-user isolated Pod & persistent PVC (`vbot-sandbox-<username>-<userid>`) dynamically provisioned by `vbot-provisionerd`.

## Quick Start (SQLite, single replica)

```bash
helm install vbot ./charts/vbot \
  --namespace vbot-system \
  --create-namespace \
  --set auth.local.password='change-me-admin-password'
```

By default:
- Uses `ghcr.io/curu-labs/vbot-controld` (tag defaults to `Chart.appVersion`).
- Stores state in a 5Gi SQLite PVC and generates independent random keys in `<release>-keys`.
- Uses `auth.mode=local` with initial admin `auth.local.username=admin` (requires non-empty `auth.local.password` or `auth.existingSecret`) and keeps `sandbox.enabled=false`.

## Production Example (PostgreSQL + Redis + OIDC + `vbot-provisionerd` + `vbot-sandbox`)

```bash
kubectl -n vbot-system create secret generic vbot-pg \
  --from-literal=pg_dsn='postgres://user:pass@postgres:5432/vbot?sslmode=require'

kubectl -n vbot-system create secret generic vbot-oidc \
  --from-literal=client_id='your-client-id' \
  --from-literal=client_secret='your-client-secret' \
  --from-literal=admin_users='alice@example.com'

helm upgrade --install vbot ./charts/vbot \
  --namespace vbot-system \
  --create-namespace \
  --set replicaCount=2 \
  --set database.type=postgres \
  --set database.existingSecret=vbot-pg \
  --set redis.enabled=true \
  --set redis.addr=redis:6379 \
  --set auth.mode=oidc \
  --set auth.existingSecret=vbot-oidc \
  --set auth.oidc.issuer=https://sso.example.com \
  --set auth.oidc.redirectUrl=https://vbot.example.com/auth/callback \
  --set sandbox.enabled=true
```

## Key Values

| Parameter | Default | Description |
| :--- | :--- | :--- |
| `global.imageRegistry` | `""` | Global image registry/prefix override for all VBot images (e.g. `harbor.internal/my-team` or `ghcr.m.daocloud.io/curu-labs`) |
| `replicaCount` | `1` | `vbot-controld` replicas (`sqlite` enforces `1`; `>1` requires `redis.enabled=true`) |
| `image.registry` | `ghcr.io/curu-labs` | Control plane image registry/prefix (overridden by `global.imageRegistry`) |
| `image.repository` | `vbot-controld` | Control plane image name |
| `keepResources` | `false` | Add `helm.sh/resource-policy: keep` to generated Secret, SQLite PVC, and sandbox Namespace |
| `existingSecret` | `""` | Pre-existing Secret (`jwt_secret`, `vault_key`, `internal_secret`, `oidc_state_secret`, `provisioner_token`) |
| `modelSecret` | `""` | Optional Secret (`llm_provider`, `llm_base_url`, `api_key`) |
| `auth.mode` | `local` | `local` or `oidc` (full enterprise IAM/OIDC overrides under `auth.oidc.*`) |
| `auth.local.username` | `admin` | Initial local admin username (`VBOT_ADMIN_USERNAME`, used when `auth.mode=local` and `auth.existingSecret` is empty) |
| `auth.local.password` | `""` | Initial local admin password (`VBOT_ADMIN_PASSWORD`, required non-empty when `auth.mode=local` and `auth.existingSecret` is empty) |
| `database.type` | `sqlite` | `sqlite` or `postgres` |
| `redis.enabled` | `false` | Enable Redis for multi-replica routing (`redis.prefix` defaults to `vbot:`) |
| `provisionerd.image.*` | `ghcr.io/curu-labs` / `vbot-provisionerd` | Standalone sandbox provisioner image (enabled with `sandbox.enabled=true`) |
| `sandbox.enabled` | `false` | Deploy `vbot-provisionerd`, sandbox namespace, RBAC, optional ResourceQuota & NetworkPolicy |
| `sandbox.image.*` | `ghcr.io/curu-labs` / `vbot-sandbox` | Per-user sandbox workspace image |
| `sandbox.networkPolicy.extraEgress` | `[]` | Extra NetworkPolicy egress rules (e.g. internal LLM gateway / Git / package mirrors) |
| `vcoderCloud.enabled` | `false` | Optional integration with external `vcoder-cloudd` & K8s Coder |
| `httpRoute.enabled` | `false` | Expose `vbot-controld` via Gateway API `HTTPRoute` (recommended) |
| `ingress.enabled` | `false` | Expose `vbot-controld` via Kubernetes `Ingress` (legacy) |
| `extraEnv` | `[]` | Extra env vars passed directly to `vbot-controld` |
