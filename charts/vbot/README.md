# VBot Helm Chart

Deploy the VBot control plane (`vbot-controld`) with optional isolated Kubernetes workspaces (`vbot-provisionerd` + per-user `vbot-sandbox` Pods and PVCs). Targets Kubernetes 1.25+ on Linux amd64 and arm64 with Helm 3.19+.

## Install

```sh
helm upgrade --install vbot oci://ghcr.io/curu-labs/charts/vbot \
  --version 0.1.0 \
  --namespace vbot-system --create-namespace --wait --timeout 5m
kubectl -n vbot-system port-forward --address 127.0.0.1 svc/vbot 8787:8787
curl http://127.0.0.1:8787/readyz
```

Check `/healthz`, `/readyz`, and `/auth/config`. If the cluster has no default StorageClass in SQLite mode, pass `--set database.sqlite.storageClass=CLASS`.

For private registries or mirrors, set `global.imageRegistry` (for example `--set global.imageRegistry=harbor.internal/vbot`) and `imagePullSecrets` (plus `sandbox.imagePullSecrets` for the dedicated sandbox namespace).

## Sign-in and model access

- **Local mode (`auth.mode=local`, default)**: On first startup (when no administrator exists in the database), `vbot-controld` creates the built-in initial administrator `admin` with password `vbot123456`. Change its password immediately after first login; restarts never overwrite it.
- **Enterprise OIDC (`auth.mode=oidc`)**: Register the HTTPS callback path `/auth/callback` in your identity provider, then set `auth.mode=oidc`, `auth.oidc.issuer`, `auth.existingSecret`, and `auth.allowedOrigins`. The Secret requires keys `client_id` and `client_secret` (and optional `admin_users`, a comma-separated list of administrator user IDs or emails).
- **Client contract enforcement**: `clientContract.min` defaults to `"3.4.0"` (`VBOT_MIN_CLIENT_CONTRACT`) so older desktop clients are prompted to upgrade before entering the workbench.
- **Shared model provider**: Set `modelSecret` to a Secret containing `llm_provider` (`openai` or `anthropic`), `llm_base_url`, and `api_key`. Users can also configure BYOK credentials after login.

Example production values (PostgreSQL + Redis + multi-replica zero-downtime rolling updates + OIDC + Kubernetes workspaces):

```yaml
replicaCount: 2
existingSecret: vbot-keys
auth:
  mode: oidc
  existingSecret: vbot-oidc
  allowedOrigins: https://vbot.example.org
  oidc:
    issuer: https://id.example.org
    redirectUrl: https://vbot.example.org/auth/callback
clientContract:
  min: "3.4.0"
database:
  type: postgres
  existingSecret: vbot-postgres
redis:
  enabled: true
  addr: redis.vbot-system.svc:6379
sandbox:
  enabled: true
  namespace: vbot-sandboxes
httpRoute:
  enabled: true
  parentRefs:
    - name: shared-gateway
  hostnames:
    - vbot.example.org
```

## State and zero-downtime upgrades

- **SQLite mode (`database.type=sqlite`)**: Runs 1 replica with `Recreate` strategy and a 5Gi PVC. Upgrades incur a brief restart window while the SQLite file lock transfers.
- **Multi-replica production mode (`database.type=postgres`, `redis.enabled=true`, `replicaCount >= 2`)**: Uses `RollingUpdate` (`maxUnavailable: 0`, `maxSurge: 1`), readiness probing on `/readyz`, a 5s `preStop` drain hook, and `terminationGracePeriodSeconds: 60`. During `helm upgrade`, draining Pods flip `/readyz` to `503`, close SSE streams cleanly for automatic client reconnect (`Last-Event-ID`), and immediately release active agent session leases for peer Pods to take over.

On first install Helm generates independent random keys (`jwt_secret`, `vault_key`, `internal_secret`, `oidc_state_secret`, `provisioner_token`) and preserves them across online upgrades. For GitOps or externally managed secrets, always provide `existingSecret`.

## Kubernetes workspaces

Enable `sandbox.enabled=true` only on a cluster with enforced NetworkPolicies and appropriate workload isolation (`sandbox.runtimeClass` such as `kata` or `gvisor` is recommended). `vbot-provisionerd` holds the namespace-scoped RBAC for the dedicated sandbox namespace, while `vbot-controld` runs with `automountServiceAccountToken: false`.

## Self-hosted Gitea MCP companion (`giteaMcp`)

For private Gitea instances that do not yet expose a native Streamable HTTP `/mcp` endpoint (e.g. Gitea < 1.24), enable the optional open-source `gitea-mcp-server` companion:

```yaml
giteaMcp:
  enabled: true
  giteaHost: https://gitea.internal.example.com
```

Then in VBot `/admin`:
1. Enable **Allow Private MCP Endpoints** in Platform Settings (if using cluster-internal service DNS).
2. Edit the **Gitea** app catalog entry:
   - `endpoint_url`: `http://<release>-gitea-mcp.<namespace>.svc:8080/mcp`
   - `service_url`: `https://gitea.internal.example.com` (used for OAuth login & VCoder Git upstream URLs).
   Each user's personal Gitea access token or OAuth token is forwarded per-request via `Authorization: Bearer <token>`.

## Standalone Feishu Channel Gateway adapter (`feishuChannel`)

Enable the optional standalone `vbot-channel-feishu` service to bridge Feishu / Lark private chats, interactive approval/question cards, and QR onboarding over the VBot Channel Gateway HTTP+HMAC protocol:

```yaml
feishuChannel:
  enabled: true
  # Pre-existing Secret containing key `channel_secret` (required)
  existingSecret: vbot-feishu-channel
  # Optional dedicated Secret containing key `vault_key` (falls back to control-plane Secret when empty)
  vaultSecret: vbot-feishu-channel
  # For multi-replica HA, switch to PostgreSQL:
  # replicaCount: 2
  # database:
  #   type: postgres
  #   existingSecret: vbot-feishu-pg
```

Then register the adapter live in VBot `/admin` → **Settings → Channel Adapters** (no restart of `vbot-controld` required):
- `channel_id`: `feishu`
- `endpoint_url`: `http://<release>-feishu-channel.<namespace>.svc:8796`
- `auth_secret`: matching `channel_secret` from `feishuChannel.existingSecret`

**Webhook routing**: Point Feishu Open Platform HTTP webhook callbacks (`/webhooks/events` and `/webhooks/card`) directly to the `<release>-feishu-channel` Service on port `8796` via your Ingress or Gateway API HTTPRoute (`vbot-controld` does not reverse-proxy vendor webhooks). Keep `vbot-controld`'s `/internal/channel-gateway/*` S2S inbound endpoints cluster-internal.

## Remote task engines

External remote task engines (such as `vcoder-cloudd`) are registered live in VBot `/admin` → **Settings → Remote Task Engines** (DB-backed with Vault-encrypted secrets; no static environment variables or `vbot-controld` restarts required).

## Licensing

The chart is MIT licensed. Control plane and sandbox components include [PolyForm Noncommercial 1.0.0](https://github.com/curu-labs/vbot-controld/blob/main/LICENSE) components.
