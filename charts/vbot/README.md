# VBot Helm chart

Deploy the VBot web workbench, its administration console and the Hub catalog as a single control plane. Optional per-user Runner Pods have a dedicated namespace and independent persistent volumes. The chart targets Kubernetes 1.25+ on Linux amd64 and arm64. Use Helm 3.19 or later and a provisioner for ReadWriteOnce volumes.

## Install

```sh
version=0.1.0
release=https://github.com/curu-labs/vbot-deploy/releases/download/office-$version
curl -fsSLO "$release/vbot-$version.tgz"
curl -fsSLO "$release/SHA256SUMS"
grep "  vbot-$version.tgz$" SHA256SUMS | sha256sum -c -
helm upgrade --install vbot "./vbot-$version.tgz" \
  --namespace vbot --create-namespace --wait --timeout 5m
kubectl -n vbot port-forward --address 127.0.0.1 svc/vbot-controld 18788:8787
```

Visit [the workbench](http://127.0.0.1:18788/) or [the admin console](http://127.0.0.1:18788/admin). Check `/healthz` and `/auth/config`. The default installation requires authentication and leaves sign-in closed. It creates no public route, default user, or sandbox permissions. If there is no default StorageClass, pass `--set database.sqlite.storageClass=CLASS`.

The chart uses `ghcr.io/curu-labs/vbot-controld`, `vbot-hub` and `vbot-machine` under the same owner. The OCI chart location is `oci://ghcr.io/curu-labs/charts/vbot`. Where registry access is unavailable, download the Docker archive for each node architecture from the same GitHub release. Verify its checksum before loading it into the node runtime or mirroring it to your own registry.

```sh
arch=amd64
archive="vbot-images-$version-linux-$arch.tar.gz"
curl -fsSLO "$release/$archive"
curl -fsSLO "$release/$archive.sha256"
sha256sum -c "$archive.sha256"
docker load -i "$archive"
```

For mirrors, override `images.controld`, `images.hub` and `images.machine` with repository names without tags. The shared `images.tag` defaults to the chart appVersion. Set `imagePullSecrets` to a list of Secret name objects for control-plane pulls. On a mixed-architecture cluster use multi-architecture indexes.

## Sign-in and model access

Supply credentials through existing Secrets in the release namespace. Keep secret values out of Helm values, command arguments, Git and CI logs.

- Use `auth.mode=local` together with `auth.existingSecret` containing `username` and `password` for a local administrator. This bootstraps the named account on startup. Treat the Secret as an administrator credential and keep it synchronized with password changes.
- For enterprise login, register the HTTPS origin with callback path `/auth/callback`. Set `auth.mode=oidc`, `auth.issuer`, `auth.origin`, `auth.existingSecret`, and a stable `organization`. Secret keys are `client_id`, `client_secret` and optionally `admin_users`, a comma-separated list of authorized IDs or emails. The default identity claim is `sub`. OIDC mode disables local and developer login.
- Use a separate HTTPS gateway if needed. Preserve WebSocket upgrades and subprotocols on `/ws/client`. Keep `/internal/` off external routes. Limit access in the identity provider and verify administration with both an ordinary user and an authorized administrator.
- For a shared provider, set `modelSecret` to a Secret containing `llm_provider` (openai or anthropic), `llm_base_url` and `api_key`. Users can also configure their own gateway after login. No model keys are included in the images.

Example site values for OIDC and PostgreSQL with optional Kubernetes workspaces:

```yaml
organization: example
auth:
  mode: oidc
  issuer: https://id.example.org
  origin: https://vbot.example.org
  existingSecret: vbot-oidc
database:
  type: postgres
  existingSecret: vbot-postgres
existingSecret: vbot-keys
sandbox:
  enabled: true
  namespace: vbot-workspaces
```

Keep site values in a separate file. Pass that file to `helm upgrade --install` with `-f`. Roll the deployment after changing a referenced Secret.

## State and upgrades

The chart runs one replica with Recreate updates. SQLite uses a 5Gi PVC by default. To supply an existing writable PVC use `database.sqlite.existingClaim`. External PostgreSQL requires a Secret with a `pg_dsn` key, TLS settings suitable for your server, and database ownership or permission to run schema migrations. Changing the backend does not migrate existing data.

On first install Helm generates four independent keys. Online Helm upgrades reuse the Secret. For GitOps, offline rendering or an externally managed deployment, always set `existingSecret` to a stable Secret containing `jwt_secret`, `vault_key`, `internal_secret`, and `oidc_state_secret`. Use at least 32 random bytes per key. An offline template with generated keys is unsuitable for repeated application. Keep the Vault key and database backups together in protected storage.

Back up the database before upgrading. Confirm schema compatibility before a rollback. Generated keys, the SQLite claim and any chart-created sandbox namespace are retained on uninstall. Reuse the same release name and namespace or explicitly reference retained objects on reinstall.

## Kubernetes workspaces

Enable `sandbox.enabled` only on a cluster with enforced NetworkPolicies and suitable workload isolation. A dedicated namespace is mandatory. By default the chart creates one with restricted Pod Security. To use a pre-created dedicated namespace set `sandbox.createNamespace=false` and configure its security policy and any registry pull credentials on its default ServiceAccount. This policy affects every Pod in that namespace. The control plane may create and delete Pods and PVCs there. Runner Pods receive no Kubernetes API token.

The default is ordinary containers. For stronger isolation, configure an installed RuntimeClass with `sandbox.runtimeClass`. Runner Pods use a 5Gi workspace PVC and an optional `sandbox.storageClass`. The policy allows cluster DNS, the control-plane endpoint and IPv4 HTTPS egress with local and reserved ranges excluded. Review it for your CNI, DNS topology and internal address space. The Runner connection uses an in-cluster WebSocket. Use cluster transport encryption if required.

Check `/admin/machines` after signing in. Verify registration, then test stop and wake with a file in `/workspace`. Stop retains that volume. Destroy deletes it. Stop all workspaces before disabling the pool or uninstalling. Review any retained volumes before removing their namespace.

## Licensing

The chart is MIT licensed. The control plane and sandbox daemon include [PolyForm Noncommercial 1.0.0](https://github.com/curu-labs/vbot-controld/blob/main/LICENSE) components. See `/usr/share/licenses/vbot` in each container for terms and notices. The chart license does not replace component licenses.
