#!/usr/bin/env bash
# Verify a non-root sandbox can keep its data over a cold restart. Only delete
# resources created by this run, never employee workspaces.
set -euo pipefail
context="${1:?supply the target kubectl context}"
image="${2:?supply a Linux test image with /bin/sh}"
ctl=(kubectl --context "$context" -n vbot-sandboxes)
pvc="$("${ctl[@]}" create -o jsonpath='{.metadata.name}' -f - <<'YAML'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  generateName: vbot-check-
  labels: {app.kubernetes.io/name: vbot-storage-check}
spec:
  accessModes: [ReadWriteOnce]
  storageClassName: longhorn
  resources:
    requests: {storage: 1Gi}
YAML
)"
[[ "$pvc" =~ ^vbot-check-[a-z0-9]+$ ]] || exit 1
pod=""
cleanup() {
  if [[ -n "$pod" ]]; then
    "${ctl[@]}" delete pod "$pod" --ignore-not-found --timeout=90s || true
  fi
  "${ctl[@]}" delete pvc "$pvc" --ignore-not-found --timeout=90s
}
trap cleanup EXIT
for mode in write read; do
  pod="$("${ctl[@]}" create -o jsonpath='{.metadata.name}' -f - <<YAML
apiVersion: v1
kind: Pod
metadata:
  generateName: vbot-check-$mode-
  labels: {app.kubernetes.io/name: vbot-storage-check}
spec:
  restartPolicy: Never
  automountServiceAccountToken: false
  securityContext:
    runAsNonRoot: true
    runAsUser: 1000
    runAsGroup: 1000
    fsGroup: 1000
    seccompProfile: {type: RuntimeDefault}
  volumes:
    - name: workspace
      persistentVolumeClaim:
        claimName: $pvc
  containers:
    - name: check
      image: $image
      command: ["/bin/sh", "-ec"]
      args:
        - |
          test ! -f /var/run/secrets/kubernetes.io/serviceaccount/token
          if [ "$mode" = write ]; then
            echo "$pvc" > /workspace/marker
          fi
          grep -qx "$pvc" /workspace/marker
      securityContext:
        allowPrivilegeEscalation: false
        capabilities: {drop: ["ALL"]}
      resources:
        requests: {cpu: 10m, memory: 32Mi}
        limits: {cpu: 100m, memory: 128Mi}
      volumeMounts:
        - {name: workspace, mountPath: /workspace}
YAML
  )"
  if ! "${ctl[@]}" wait --for=jsonpath='{.status.phase}'=Succeeded "pod/$pod" --timeout=150s; then
    "${ctl[@]}" get events --field-selector "involvedObject.name=$pod" | tail -6
    exit 1
  fi
  "${ctl[@]}" delete pod "$pod" --timeout=90s
  pod=""
done
echo 'Cold restart and persistent storage checks passed.'
