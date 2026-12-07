# VBot Deploy

[![Validate Deployment Manifests](https://github.com/curu-labs/vbot-deploy/actions/workflows/ci.yml/badge.svg)](https://github.com/curu-labs/vbot-deploy/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

**[VBot](https://github.com/curu-labs/vbot) 云端持久工作区镜像构建、Docker Compose 自托管编排与 Kubernetes 集群部署清单。**

> **状态说明**：VBot 目前处于活跃开发阶段。本仓库提供单机容器化自托管与多实例集群部署基线，对外部署前请务必按下方清单完成独立密钥生成、OIDC 身份认证接入与存储持久化验证。

## 目录结构

| 路径 | 说明 |
| :--- | :--- |
| [`compose/`](compose/) | 基于预构建镜像的单机自托管编排（PostgreSQL + Redis + `provisionerd` + `bot-controld`）及环境变量模板 [`.env.example`](compose/.env.example) |
| [`images/`](images/) | 独立多阶段镜像构建文件：`controld.Dockerfile`（控制面与 Web 工作台）、`provisionerd.Dockerfile`（机器供给守护）与 `machine.Dockerfile`（每用户持久云工作区镜像，含 `vcoder-runner`、`vm-browserd`、Xvnc/noVNC 与 Chromium） |
| [`k8s/`](k8s/) | 面向多实例水平扩展的 Kubernetes 清单（含 Kata RuntimeClass、RBAC、HPA 及限制沙箱访问元数据与内网网段的 `NetworkPolicy`） |

## 1. 构建镜像（本地或私有镜像仓库）

若尚未从 `ghcr.io/curu-labs/*` 拉取预发布镜像，可直接基于指定版本的 `curu-labs/vbot` 源码标签在宿主机完成构建：

```bash
VBOT_REF=main

docker build --build-arg VBOT_REF=${VBOT_REF} \
  -t ghcr.io/curu-labs/vbot-controld:latest \
  -f images/controld.Dockerfile images

docker build --build-arg VBOT_REF=${VBOT_REF} \
  -t ghcr.io/curu-labs/vbot-provisionerd:latest \
  -f images/provisionerd.Dockerfile images

docker build --build-arg VBOT_REF=${VBOT_REF} \
  -t ghcr.io/curu-labs/vbot-runner:latest \
  -f images/machine.Dockerfile images
```

## 2. 使用 Docker Compose 启动单机自托管栈

```bash
cd compose
cp .env.example .env
# 编辑 .env：使用 `openssl rand -hex 32` 替换 POSTGRES_PASSWORD、PROVISIONER_TOKEN、
# VCODER_JWT_SECRET 与 VCODER_MASTER_KEY，并按需配置 OIDC 登录参数

mkdir -p /var/lib/vbot/machines
docker compose up -d
```

## 3. 安全基线核对项

1. **禁止在公网开启开发登录**：对外部署必须保持 `VCODER_DEV_SSO=0`，并配置正式 OIDC 身份提供商参数。
2. **凭据金库主密钥备份**：`VCODER_MASTER_KEY` 用于加密数据库中的用户第三方 Token 与 BYOK 模型密钥（AES-256-GCM），丢失将导致已保存凭据无法解密。
3. **沙箱网络隔离**：Kubernetes 环境请确保 CNI 插件完整支持 [`k8s/vbot-stack.yaml`](k8s/vbot-stack.yaml) 中的 `NetworkPolicy`，阻断云工作区访问云厂商元数据地址（`169.254.169.254/32`）与控制面内网数据库。

基于 [MIT License](LICENSE) 开源。
