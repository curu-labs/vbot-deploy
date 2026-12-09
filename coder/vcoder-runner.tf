# Unified VCoder Cloud Runner Autostart Module for Existing Kubernetes Coder Templates
# Drop into your existing Coder Workspace Terraform template (`coder/coder` >= 0.23.0).
#
# Invariants:
# 1. `run_on_start = true` & `start_blocks_login = false`: auto-starts `vcoder-runner` in background
#    whenever the developer's persistent Coder Workspace Pod boots or wakes from hibernation.
# 2. Never touches the developer's primary working directory directly; `vcoder-cloudd` confines every
#    coding task inside `~/.vcoder/worktrees/<repo>-<task_id>` with `lock = true`.
# 3. Reads per-user pairing credentials from `~/.vcoder/cloud-runner.env` (generated one-click in VBot).
# 4. Installs the pinned `vcoder-runner` from the agent-core GitHub Release into
#    `~/.vcoder/bin/<version>/` after verifying its published sha256; nothing is written outside `~/.vcoder`.

variable "vcoder_agent_id" {
  type        = string
  description = "ID of the primary `coder_agent` resource in your Coder workspace template (e.g. coder_agent.main.id)."
}

variable "vcoder_cloud_ws_url" {
  type        = string
  default     = "ws://vcoder-cloudd.vcoder-system.svc.cluster.local:8788/ws/runner"
  description = "Default cluster-internal or ingress WebSocket endpoint of `vcoder-cloudd`."
}

variable "vcoder_runner_version" {
  type        = string
  default     = "v0.1.0"
  description = "agent-core release whose prebuilt `vcoder-runner` is downloaded (keep equal to the agent-core version in vcoder-cloud/go.mod). Set to \"\" to use a `vcoder-runner` preinstalled in the image instead."

  validation {
    condition     = var.vcoder_runner_version == "" || can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.vcoder_runner_version))
    error_message = "vcoder_runner_version must be a release tag such as v0.1.0, or \"\"."
  }
}

variable "vcoder_runner_download_base" {
  type        = string
  default     = "https://github.com/curu-labs/agent-core/releases/download"
  description = "Base URL of the agent-core release assets; point it at an internal mirror for air-gapped clusters."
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

    RUNNER_VERSION="${var.vcoder_runner_version}"
    if [ -n "$RUNNER_VERSION" ]; then
      case "$(uname -m)" in
        x86_64 | amd64) RUNNER_ARCH="linux-amd64" ;;
        aarch64 | arm64) RUNNER_ARCH="linux-arm64" ;;
        *)
          echo "[vcoder-runner] unsupported architecture $(uname -m); skipping autostart."
          exit 0
          ;;
      esac
      RUNNER_DIR="$HOME/.vcoder/bin/$RUNNER_VERSION"
      RUNNER_BIN="$RUNNER_DIR/vcoder-runner"
      if [ ! -x "$RUNNER_BIN" ]; then
        ASSET="vcoder-runner-$${RUNNER_VERSION}-$${RUNNER_ARCH}"
        BASE="${var.vcoder_runner_download_base}/$${RUNNER_VERSION}"
        TMP_DIR="$(mktemp -d)"
        trap 'rm -rf "$TMP_DIR"' EXIT
        if ! curl -fsSL --retry 3 -o "$TMP_DIR/$ASSET" "$BASE/$ASSET" ||
          ! curl -fsSL --retry 3 -o "$TMP_DIR/$ASSET.sha256" "$BASE/$ASSET.sha256"; then
          echo "[vcoder-runner] failed to download $ASSET from $BASE; skipping autostart."
          exit 0
        fi
        if command -v sha256sum >/dev/null 2>&1; then
          (cd "$TMP_DIR" && sha256sum -c "$ASSET.sha256" >/dev/null) || {
            echo "[vcoder-runner] sha256 mismatch for $ASSET; refusing to install."
            exit 1
          }
        else
          (cd "$TMP_DIR" && shasum -a 256 -c "$ASSET.sha256" >/dev/null) || {
            echo "[vcoder-runner] sha256 mismatch for $ASSET; refusing to install."
            exit 1
          }
        fi
        mkdir -p "$RUNNER_DIR"
        install -m 0755 "$TMP_DIR/$ASSET" "$RUNNER_BIN"
        echo "[vcoder-runner] installed $RUNNER_VERSION ($RUNNER_ARCH) to $RUNNER_BIN"
      fi
    elif command -v vcoder-runner >/dev/null 2>&1; then
      RUNNER_BIN="$(command -v vcoder-runner)"
    else
      echo "[vcoder-runner] vcoder_runner_version is empty and no vcoder-runner is preinstalled; skipping autostart."
      exit 0
    fi

    if ! "$RUNNER_BIN" --help >/dev/null 2>&1; then
      echo "[vcoder-runner] $RUNNER_BIN cannot run on this image (check the glibc version); skipping autostart."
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

    nohup "$RUNNER_BIN" \
      --connect "$WS_URL" \
      --runner-id "$RUNNER_ID" \
      --workspace "$HOME" \
      --mode vm \
      --token "$RUNNER_TOKEN" \
      >>"$HOME/.vcoder/vcoder-runner.log" 2>&1 &

    echo "[vcoder-runner] started in background for $${RUNNER_ID} -> $${WS_URL}"
  EOT
}
