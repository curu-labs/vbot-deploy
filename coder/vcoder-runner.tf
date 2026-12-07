# Unified VCoder Cloud Runner Autostart Module for Existing Kubernetes Coder Templates
# Drop into your existing Coder Workspace Terraform template (`coder/coder` >= 0.23.0).
#
# Invariants:
# 1. `run_on_start = true` & `start_blocks_login = false`: auto-starts `vcoder-runner` in background
#    whenever the developer's persistent Coder Workspace Pod boots or wakes from hibernation.
# 2. Never touches the developer's primary working directory directly; `vcoder-cloudd` confines every
#    coding task inside `~/.vcoder/worktrees/<repo>-<task_id>` with `lock = true`.
# 3. Reads per-user pairing credentials from `~/.vcoder/cloud-runner.env` (generated one-click in VBot).

variable "vcoder_agent_id" {
  type        = string
  description = "ID of the primary `coder_agent` resource in your Coder workspace template (e.g. coder_agent.main.id)."
}

variable "vcoder_cloud_ws_url" {
  type        = string
  default     = "ws://vcoder-cloudd.vcoder-system.svc.cluster.local:8788/ws/runner"
  description = "Default cluster-internal or ingress WebSocket endpoint of `vcoder-cloudd`."
}

data "coder_workspace" "vcoder_current" {}
data "coder_workspace_owner" "vcoder_owner" {}

resource "coder_script" "vcoder_runner" {
  agent_id           = var.vcoder_agent_id
  display_name       = "VCoder Cloud Runner"
  icon               = "/icon/code.svg"
  run_on_start       = true
  start_blocks_login = false

  script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail

    mkdir -p "$HOME/.vcoder/worktrees"
    chmod 700 "$HOME/.vcoder"

    if ! command -v vcoder-runner >/dev/null 2>&1; then
      echo "[vcoder-runner] binary not installed in image (/usr/local/bin/vcoder-runner); skipping autostart."
      exit 0
    fi

    ENV_FILE="$HOME/.vcoder/cloud-runner.env"
    if [ -f "$ENV_FILE" ]; then
      set -a
      # shellcheck disable=SC1090
      . "$ENV_FILE"
      set +a
    fi

    WS_URL="$${VCODER_CLOUD_WS_URL:-$${VCODER_CONTROL_WS:-${var.vcoder_cloud_ws_url}}}"
    RUNNER_TOKEN="$${VCODER_RUNNER_TOKEN:-$${VCODER_DEVICE_TOKEN:-}}"
    RUNNER_ID="coder:${data.coder_workspace_owner.vcoder_owner.name}:${data.coder_workspace.vcoder_current.name}"

    if [ -z "$RUNNER_TOKEN" ]; then
      echo "[vcoder-runner] $ENV_FILE has no VCODER_RUNNER_TOKEN yet; pair once in VBot Workbench -> Connections -> K8s Coder."
      exit 0
    fi

    if pgrep -f "vcoder-runner.*--runner-id $${RUNNER_ID}" >/dev/null 2>&1; then
      echo "[vcoder-runner] already running for $${RUNNER_ID}."
      exit 0
    fi

    nohup vcoder-runner \
      --connect "$WS_URL" \
      --runner-id "$RUNNER_ID" \
      --workspace "$HOME" \
      --mode vm \
      --token "$RUNNER_TOKEN" \
      >>"$HOME/.vcoder/vcoder-runner.log" 2>&1 &

    echo "[vcoder-runner] started in background for $${RUNNER_ID} -> $${WS_URL}"
  EOT
}
