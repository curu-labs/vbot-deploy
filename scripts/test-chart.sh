#!/usr/bin/env bash
# Offline contract checks for the public chart. Generated Secrets stay in memory.
set -euo pipefail
cd "$(dirname "$0")/.."
helm lint --strict charts/vbot --namespace office
python3 -I - <<'PY'
from base64 import b64decode
from pathlib import Path
import subprocess
import yaml

chart = Path("charts/vbot")
version = yaml.safe_load((chart / "Chart.yaml").read_text())["appVersion"]
images = yaml.safe_load((chart / "values.yaml").read_text())["images"]
keys = {"jwt_secret", "vault_key", "internal_secret", "oidc_state_secret"}


def render(*values, upgrade=False, reject=False):
    cmd = ["helm", "template", "example", str(chart), "--namespace", "office"]
    if upgrade:
        cmd.append("--is-upgrade")
    for item in values:
        cmd.extend(["--set", item])
    result = subprocess.run(cmd, text=True, capture_output=True)
    if reject:
        assert result.returncode != 0, f"unexpectedly accepted {values}, upgrade={upgrade}"
        return
    assert result.returncode == 0, result.stderr
    docs = [doc for doc in yaml.safe_load_all(result.stdout) if doc]
    obj = {doc["kind"]: doc for doc in docs}
    assert len(obj) == len(docs), "unexpected duplicate resource kind"
    pod = obj["Deployment"]["spec"]["template"]["spec"]
    assert pod["automountServiceAccountToken"] is False
    container, = pod["containers"]
    env = {e["name"]: e for e in container["env"]}
    assert "VBOT_DEV_SSO" not in env and "-dev-sso" not in container["args"]
    return obj, pod, container["args"], env


def check_ref(env, name, secret, key):
    assert env[name]["valueFrom"]["secretKeyRef"] == {"name": secret, "key": key}, name


base, pod, args, env = render()
assert set(base) == {"Deployment", "Service", "Secret", "PersistentVolumeClaim"}
assert base["Service"]["spec"]["type"] == "ClusterIP"
assert base["Deployment"]["spec"]["replicas"] == 1
assert pod["containers"][0]["image"] == f"{images['controld']}:{version}"
assert pod["initContainers"][0]["image"] == f"{images['hub']}:{version}"
assert "serviceAccountName" not in pod and "imagePullSecrets" not in pod
assert all("projected" not in v and "secret" not in v for v in pod["volumes"])
assert "-sandbox-driver=none" in args
assert env["VBOT_DISABLE_LOCAL_LOGIN"]["value"] == "true"
assert not any(k.startswith(("VBOT_ADMIN_", "VBOT_OIDC_CLIENT_")) for k in env)
for kind in ("PersistentVolumeClaim", "Secret"):
    assert base[kind]["metadata"]["annotations"]["helm.sh/resource-policy"] == "keep"
data = base["Secret"]["data"]
assert set(data) == keys and len(set(data.values())) == len(keys)
assert all(len(b64decode(v, validate=True)) >= 32 for v in data.values())
for key in keys:
    check_ref(env, "VBOT_" + key.upper(), base["Secret"]["metadata"]["name"], key)
assert {"claimName": base["PersistentVolumeClaim"]["metadata"]["name"]} in [
    v.get("persistentVolumeClaim") for v in pod["volumes"]]

# Offline lookup cannot see a previously generated Secret. Never replace it silently.
render(upgrade=True, reject=True)
old, pod, _, env = render("existingSecret=previous-keys", "database.sqlite.existingClaim=previous-data",
                          "auth.mode=local", "auth.existingSecret=local-account", upgrade=True)
assert set(old) == {"Deployment", "Service"}
assert any(v.get("persistentVolumeClaim") == {"claimName": "previous-data"} for v in pod["volumes"])
for key in keys:
    check_ref(env, "VBOT_" + key.upper(), "previous-keys", key)
assert env["VBOT_DISABLE_LOCAL_LOGIN"]["value"] == "false" and "VBOT_OIDC_CLIENT_ID" not in env
for key in ("username", "password"):
    check_ref(env, "VBOT_ADMIN_" + key.upper(), "local-account", key)

oidc = ("auth.mode=oidc", "auth.existingSecret=login", "auth.issuer=https://iam.example.org",
        "auth.origin=https://vbot.example.org")
pg, pod, _, env = render(*oidc, "database.type=postgres", "database.existingSecret=database")
assert "PersistentVolumeClaim" not in pg and "VBOT_DB_PATH" not in env
assert not any("persistentVolumeClaim" in v for v in pod["volumes"])
check_ref(env, "VBOT_PG_DSN", "database", "pg_dsn")
assert env["VBOT_DISABLE_LOCAL_LOGIN"]["value"] == "true" and "VBOT_ADMIN_PASSWORD" not in env
assert env["VBOT_OIDC_REDIRECT_URL"]["value"] == "https://vbot.example.org/auth/callback"
assert env["VBOT_OIDC_ISSUER"]["value"] == "https://iam.example.org"
for key in ("client_id", "client_secret"):
    check_ref(env, "VBOT_OIDC_" + key.upper(), "login", key)

enabled = "sandbox.enabled=true"
scoped = {"Role", "RoleBinding", "NetworkPolicy", "ResourceQuota"}
for create, namespace in [(True, "office-example-work"), (False, "existing-work")]:
    options = [] if create else ["sandbox.createNamespace=false", f"sandbox.namespace={namespace}"]
    obj, pod, args, _ = render(enabled, *options, "sandbox.quota.pods=4", "sandbox.quota.claims=8",
                               "sandbox.quota.storage=40Gi")
    assert set(obj) == set(base) | scoped | {"ServiceAccount"} | ({"Namespace"} if create else set())
    if create:
        ns = obj["Namespace"]["metadata"]
        assert ns["name"] == namespace and ns["annotations"]["helm.sh/resource-policy"] == "keep"
        assert ns["labels"]["pod-security.kubernetes.io/enforce"] == "restricted"
    assert all(obj[k]["metadata"]["namespace"] == namespace for k in scoped)
    assert "-sandbox-driver=k8s" in args and f"-sandbox-k8s-ns={namespace}" in args
    assert f"-sandbox-runner-image={images['machine']}:{version}" in args
    assert "-sandbox-ws-url=ws://example-controld.office.svc:8787/ws/runner" in args
    assert obj["ServiceAccount"]["automountServiceAccountToken"] is False
    assert pod["serviceAccountName"] == obj["ServiceAccount"]["metadata"]["name"] == "example-controld"
    assert any("serviceAccountToken" in s for v in pod["volumes"] for s in v.get("projected", {}).get("sources", []))
    assert obj["Role"]["rules"] == [{"apiGroups": [""], "resources": ["pods", "persistentvolumeclaims"],
                                     "verbs": ["create", "delete"]}]
    binding = obj["RoleBinding"]
    assert binding["roleRef"]["name"] == obj["Role"]["metadata"]["name"]
    assert binding["subjects"] == [{"kind": "ServiceAccount", "namespace": "office", "name": "example-controld"}]
    assert obj["ResourceQuota"]["spec"]["hard"] == {"pods": "4", "persistentvolumeclaims": "8", "requests.storage": "40Gi"}
    policy = obj["NetworkPolicy"]["spec"]
    assert policy["podSelector"] == {} and policy["ingress"] == []
    assert set(policy["policyTypes"]) == {"Ingress", "Egress"}
    dns, control, public = policy["egress"]
    assert {(p["protocol"], p["port"]) for p in dns["ports"]} == {("UDP", 53), ("TCP", 53)}
    assert dns["to"][0]["namespaceSelector"]["matchLabels"]["kubernetes.io/metadata.name"] == "kube-system"
    assert control["ports"] == [{"port": 8787, "protocol": "TCP"}]
    assert control["to"] == [{"namespaceSelector": {"matchLabels": {"kubernetes.io/metadata.name": "office"}},
                               "podSelector": {"matchLabels": obj["Service"]["spec"]["selector"]}}]
    assert public["ports"] == [{"port": 443, "protocol": "TCP"}]
    block, = public["to"]
    assert block["ipBlock"]["cidr"] == "0.0.0.0/0"
    assert {"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16"} <= set(block["ipBlock"]["except"])

for invalid in [
    ("auth.mode=dev", "auth.existingSecret=login"), ("auth.mode=local",), ("auth.mode=oidc",),
    (*oidc, "auth.origin=http://vbot.example.org"), (*oidc, "auth.issuer=http://iam.example.org"),
    (*oidc, "auth.origin=https://vbot.example.org/admin"), ("database.type=postgres",),
    ("database.type=mysql",), (enabled, "sandbox.namespace=office"), (enabled, "sandbox.namespace=default"),
    (enabled, "sandbox.namespace=kube-system"), (enabled, "sandbox.quota.pods=0"),
]:
    render(*invalid, reject=True)
print("VBot public Helm chart checks passed.")
PY
