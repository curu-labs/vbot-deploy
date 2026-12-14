# Unified VCoder Cloud Agent Bridge (`vcoder-agentd`) Autostart Module for Kubernetes Coder Templates
# Drop into your existing Coder Workspace Terraform template (`coder/coder` >= 0.23.0).
#
# Invariants:
# 1. `run_on_start = true` & `start_blocks_login = false`: auto-starts `vcoder-agentd` in background
#    whenever the developer's persistent Coder Workspace Pod boots or wakes from hibernation.
# 2. Never touches the developer's primary working directory directly; every task runs inside an
#    isolated locked Git worktree under `~/.vcoder/worktrees/<slug>` based on `origin/<base>`.
# 3. Delegates SWE execution to the preinstalled official headless `vcoder` CLI via stream-json SDK,
#    routing LLM traffic strictly through `vcoder-cloudd`'s zero-secret `/v1/llm-proxy`.
# 4. Installs the pinned static Go `vcoder-agentd` binary from `curu-labs/vcoder-cloud` Releases
#    into `~/.vcoder/bin/<version>/` after verifying its published sha256.

variable "vcoder_agent_id" {
  type        = string
  description = "ID of the primary `coder_agent` resource in your Coder workspace template (e.g. coder_agent.main.id)."
}

variable "vcoder_cloud_ws_url" {
  type        = string
  default     = "ws://vcoder-cloudd.vbot-system.svc.cluster.local:8788/ws/runner"
  description = "Default cluster-internal or ingress WebSocket endpoint of `vcoder-cloudd`."
}

variable "vcoder_runner_version" {
  type        = string
  default     = "v0.4.0"
  description = "vcoder-cloud release whose static `vcoder-agentd` binary is downloaded. Set to \"\" to use a `vcoder-agentd` preinstalled in the image instead."

  validation {
    condition     = var.vcoder_runner_version == "" || can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.vcoder_runner_version))
    error_message = "vcoder_runner_version must be a release tag such as v0.4.0, or \"\"."
  }
}

variable "vcoder_runner_download_base" {
  type        = string
  default     = "https://github.com/curu-labs/vcoder-cloud/releases/download"
  description = "Base URL of the vcoder-cloud release assets; point it at an internal mirror for air-gapped clusters."
}

variable "vcoder_cli_bin" {
  type        = string
  default     = "vcoder"
  description = "Name or absolute path of the preinstalled official `vcoder` CLI binary inside the Coder workspace image."
}

data "coder_workspace" "vcoder_current" {}
data "coder_workspace_owner" "vcoder_owner" {}

resource "coder_script" "vcoder_runner" {
  agent_id           = var.vcoder_agent_id
  display_name       = "VCoder Cloud Agent"
  icon               = "/icon/code.svg"
  run_on_start       = true
  start_blocks_login = false

  script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail

    mkdir -p "$HOME/.vcoder/worktrees"
    chmod 700 "$HOME/.vcoder"

    CLI_BIN="${var.vcoder_cli_bin}"
    if ! command -v "$CLI_BIN" >/dev/null 2>&1; then
      echo "[vcoder-agentd] preinstalled '$CLI_BIN' CLI not found on PATH; skipping autostart."
      exit 0
    fi

    AGENT_VERSION="${var.vcoder_runner_version}"
    if [ -n "$AGENT_VERSION" ]; then
      case "$(uname -m)" in
        x86_64 | amd64) AGENT_ARCH="linux-amd64" ;;
        aarch64 | arm64) AGENT_ARCH="linux-arm64" ;;
        *)
          echo "[vcoder-agentd] unsupported architecture $(uname -m); skipping autostart."
          exit 0
          ;;
      esac
      AGENT_DIR="$HOME/.vcoder/bin/$AGENT_VERSION"
      AGENT_BIN="$AGENT_DIR/vcoder-agentd"
      if [ ! -x "$AGENT_BIN" ]; then
        ASSET="vcoder-agentd-$${AGENT_VERSION}-$${AGENT_ARCH}"
        BASE="${var.vcoder_runner_download_base}/$${AGENT_VERSION}"
        TMP_DIR="$(mktemp -d)"
        trap 'rm -rf "$TMP_DIR"' EXIT
        if ! curl -fsSL --retry 3 -o "$TMP_DIR/$ASSET" "$BASE/$ASSET" ||
          ! curl -fsSL --retry 3 -o "$TMP_DIR/$ASSET.sha256" "$BASE/$ASSET.sha256"; then
          echo "[vcoder-agentd] failed to download $ASSET from $BASE; skipping autostart."
          exit 0
        fi
        if command -v sha256sum >/dev/null 2>&1; then
          (cd "$TMP_DIR" && sha256sum -c "$ASSET.sha256" >/dev/null) || {
            echo "[vcoder-agentd] sha256 mismatch for $ASSET; refusing to install."
            exit 1
          }
        else
          (cd "$TMP_DIR" && shasum -a 256 -c "$ASSET.sha256" >/dev/null) || {
            echo "[vcoder-agentd] sha256 mismatch for $ASSET; refusing to install."
            exit 1
          }
        fi
        mkdir -p "$AGENT_DIR"
        install -m 0755 "$TMP_DIR/$ASSET" "$AGENT_BIN"
        echo "[vcoder-agentd] installed $AGENT_VERSION ($AGENT_ARCH) to $AGENT_BIN"
      fi
    elif command -v vcoder-agentd >/dev/null 2>&1; then
      AGENT_BIN="$(command -v vcoder-agentd)"
    else
      echo "[vcoder-agentd] vcoder_runner_version is empty and no vcoder-agentd is preinstalled; skipping autostart."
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
      echo "[vcoder-agentd] $ENV_FILE has no VCODER_RUNNER_TOKEN yet; pair once in VBot Workbench -> Connections -> K8s Coder."
      exit 0
    fi

    if pgrep -f "vcoder-agentd.*--runner-id $${RUNNER_ID}" >/dev/null 2>&1; then
      echo "[vcoder-agentd] already running for $${RUNNER_ID}."
      exit 0
    fi

    nohup "$AGENT_BIN" \
      --ws-url "$WS_URL" \
      --runner-id "$RUNNER_ID" \
      --workspace "$HOME" \
      --cli-bin "$CLI_BIN" \
      --token "$RUNNER_TOKEN" \
      >>"$HOME/.vcoder/vcoder-agentd.log" 2>&1 &

    echo "[vcoder-agentd] started in background for $${RUNNER_ID} -> $${WS_URL} (cli=$CLI_BIN)"
  EOT
}
