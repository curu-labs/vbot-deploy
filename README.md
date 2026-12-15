# VBot & VCoder Cloud Deploy

**[VBot Helm Chart](charts/vbot/README.md)** · [下载 Helm 安装包和双架构镜像](https://github.com/curu-labs/vbot-deploy/releases/tag/office-0.1.0) · [发布流程](releases/README.md)

Chart 支持工作台、管理界面、SQLite 或 PostgreSQL、OIDC 登录和可选的 Kubernetes 云电脑。默认仅创建集群内部服务，关闭登录。Chart 采用 MIT 许可，控制面与沙箱守护进程另有组件许可。

[![Validate Deployment Manifests](https://github.com/curu-labs/vbot-deploy/actions/workflows/ci.yml/badge.svg)](https://github.com/curu-labs/vbot-deploy/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**[VBot App](https://github.com/curu-labs/vbot-app) / [VBot Control Plane](https://github.com/curu-labs/vbot-controld)（7×24 轻办公云电脑与团队协同控制面）、[VCoder Cloud](https://github.com/curu-labs/vcoder-cloud)（依托既有 K8s Coder 常驻工作区的云端自主编程引擎）与 [VBot Hub](https://github.com/curu-labs/vbot-hub)（声明式岗位/技能/MCP 目录）的容器镜像构建、Coder Terraform 自启动脚本、Docker Compose 自托管编排与 Kubernetes 集群部署清单。**

> **双层工作区与纯化控制面架构**：
> - **纯 Go 办公控制面（`vbot-controld`）+ 持久轻办公云电脑（Office VM）**：`controld` 已与桌面客户端（`vbot-app`）及声明式资产仓（`vbot-hub`）完全解耦，镜像零打包业务模板，运行时通过外部卷 / `git-sync` 动态热同步 [`vbot-hub`](https://github.com/curu-labs/vbot-hub)（`bots/`、`skills/`、`mcp/`）；每位用户独占轻量持久化 `/workspace` 云电脑（含 `vbot-runner`、`sandboxd`、Python 与办公文档工具；K8s 模式下使用 `5Gi` 独立 PVC，空闲 30 分钟仅回收计算 Pod 而保留办公文件与浏览器登录态）。
> - **K8s Coder 常驻研发工作区 + VCoder Cloud**：仓库级软件工程任务派发至 `vcoder-cloudd`，通过用户个人 Coder Token 按需唤醒既有 Coder Workspace，并在 `~/.vcoder/worktrees/<repo>-<task_id>` 隔离工作树内执行编码、测试与 PR 提审。

## 目录结构

需要部署当前工作树、管理界面和按用户分配的普通容器 Pod 时，请使用 [Kubernetes 内网部署指南](k8s/office/README.md)。这套配置使用独立 PostgreSQL、Longhorn 工作卷和内网 Service，默认关闭登录。

| 路径 | 说明 |
| :--- | :--- |
| [`versions.yaml`](versions.yaml) | 跨仓制品与内容标签单一清单（契约 C6：`vbot_runner`、`vbot_hub`、服务镜像版本） |
| [`coder/`](coder/) | 嵌入既有 K8s Coder Workspace Terraform 模板的统一自启动模块 [`vcoder-runner.tf`](coder/vcoder-runner.tf)（`coder_script`，`run_on_start = true`） |
| [`compose/`](compose/) | 单机自托管编排（PostgreSQL 双库隔离 + Redis 分库 + `provisionerd` + `vcoder-cloudd` + `controld`）及环境变量模板 [`.env.example`](compose/.env.example) |
| [`images/`](images/) | 多阶段镜像构建文件：`controld.Dockerfile`（`cmd/controld`）、`vcoder-cloudd.Dockerfile`、`provisionerd.Dockerfile` 与 `machine.Dockerfile`（`vbot-runner` + `cmd/sandboxd`） |
| [`k8s/`](k8s/) | 多实例 Kubernetes 清单 [`vbot-stack.yaml`](k8s/vbot-stack.yaml)（双服务独立 Secret `vbot-controld-secrets` / `vcoder-cloud-secrets`、Kata RuntimeClass、持久化办公 PVC RBAC、HPA 与 `NetworkPolicy`） |

## 1. 在既有 K8s Coder 模板中接入 `vcoder-agentd` 自启动

将 [`coder/vcoder-runner.tf`](coder/vcoder-runner.tf) 加入现有 Coder Kubernetes Workspace Terraform 模板（镜像需预装官方 `vcoder` CLI）：

```hcl
module "vcoder_runner" {
  source                = "./coder"
  vcoder_agent_id       = coder_agent.main.id
  vcoder_cloud_ws_url   = "ws://vcoder-cloudd.vbot-system.svc.cluster.local:8788/ws/runner"
  vcoder_runner_version = "v0.4.0" # 对应 curu-labs/vcoder-cloud 发布的静态 vcoder-agentd 版本
}
```

`vcoder-agentd` 由 [`curu-labs/vcoder-cloud`](https://github.com/curu-labs/vcoder-cloud) Releases 发布（纯 Go 静态编译，无 glibc 依赖）。脚本按 `vcoder_runner_version` 下载对应架构（`linux-amd64` / `linux-arm64`）的预编译二进制，校验 `.sha256` 后安装到 `~/.vcoder/bin/<version>/`，不写入 `~/.vcoder` 以外的任何位置；校验失败即拒绝安装。离线集群可将 `vcoder_runner_download_base` 指向内网镜像，或设为 `vcoder_runner_version = ""` 改用镜像中预装的 `vcoder-agentd`。

开发者首次在 VBot 桌面工作台 **「外部连接 → K8s Coder」** 填入个人 Coder Token 并执行一次性的 `~/.vcoder/cloud-runner.env` 配对命令后，每次 Coder Workspace 启动或从休眠唤醒时均自动后台拉起 `vcoder-agentd`，通过流式 SDK 驱动容器内预装的 `vcoder` CLI。

## 2. 构建镜像（本地或私有镜像仓库）

办公云电脑镜像中的 `vbot-runner` 直接消费纯 Rust 底层仓 [`curu-labs/agent-core`](https://github.com/curu-labs/agent-core) Releases 发布的静态二进制（含 `.sha256` 校验）。`VBOT_RUNNER_VERSION` 必须与 `versions.yaml`、`vbot-controld` CI 及 `vbot-app/crates/Cargo.toml` 锁定的版本一致。

```bash
VBOT_CONTROLD_REF=main
VCODER_CLOUD_REF=main
VBOT_RUNNER_VERSION=v0.4.0

docker build \
  --build-arg VBOT_CONTROLD_REF=${VBOT_CONTROLD_REF} \
  -t ghcr.io/curu-labs/vbot-controld:v0.4.0 \
  -f images/controld.Dockerfile images

docker build \
  --build-arg VCODER_CLOUD_REF=${VCODER_CLOUD_REF} \
  -t ghcr.io/curu-labs/vcoder-cloudd:v0.4.0 \
  -f images/vcoder-cloudd.Dockerfile images

docker build \
  --build-arg VBOT_CONTROLD_REF=${VBOT_CONTROLD_REF} \
  -t ghcr.io/curu-labs/vbot-provisionerd:v0.4.0 \
  -f images/provisionerd.Dockerfile images

docker build \
  --build-arg VBOT_RUNNER_VERSION=${VBOT_RUNNER_VERSION} \
  --build-arg VBOT_CONTROLD_REF=${VBOT_CONTROLD_REF} \
  -t ghcr.io/curu-labs/vbot-runner:v0.4.0 \
  -f images/machine.Dockerfile images
```

## 3. 使用 Docker Compose 启动单机自托管栈

```bash
cd compose
cp .env.example .env
# 编辑 .env：使用 `openssl rand -hex 32` 替换 POSTGRES_PASSWORD、PROVISIONER_TOKEN、
# VCODER_JWT_SECRET、VCODER_MASTER_KEY 与 VCODER_SERVICE_TOKEN，并按需配置 VBOT_CODER_URL / OIDC

mkdir -p /var/lib/vbot/machines
git clone https://github.com/curu-labs/vbot-hub.git /var/lib/vbot/hub
docker compose up -d
```

## 4. 安全基线核对项

1. **禁止在公网开启开发登录**：对外部署必须保持 `VBOT_DEV_SSO=0`（正式二进制未带 `-tags devsso` 也会直接拒绝启动），并配置正式 OIDC 身份提供商参数。
2. **双服务凭据与存储隔离**：`vbot-controld`（`vbot-controld-secrets`、`VBOT_JWT_SECRET`、`VBOT_VAULT_KEY`、`VBOT_OIDC_STATE_SECRET`、`vbot` DB）与 `vcoder-cloud`（`vcoder-cloud-secrets`、`VCODER_CLOUD_JWT_SECRET`、`VCODER_CLOUD_MASTER_KEY`、`vcoder_cloud` DB）严格使用独立密钥、独立库与独立 Redis 逻辑库；`VBOT_VAULT_KEY` / `VCODER_CLOUD_MASTER_KEY` 须做好备份。
3. **沙箱网络隔离**：Kubernetes 环境请确保 CNI 插件完整支持 [`k8s/vbot-stack.yaml`](k8s/vbot-stack.yaml) 中的 `NetworkPolicy`，阻断轻办公云电脑访问云厂商元数据地址（`169.254.169.254/32`）及全部 RFC1918/CGNAT 内网网段。

基于 [MIT License](LICENSE) 开源。
