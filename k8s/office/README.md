# VBot 内网部署

此目录用于独立部署 VBot。控制面进程提供同源 Web 工作台和管理页。集群内地址为 `http://vbot-controld.vbot-system.svc:8787`，管理入口为 `/admin` 和 `/admin/machines`。未创建公网入口。初次部署要求身份验证，同时关闭开发、密码和 OIDC 登录，管理端只显示未开放登录提示。管理员名单默认为空。

## 运行边界

- 使用一份 `controld`、独立 Hub 初始化镜像和 Zalando Postgres Operator 管理的 PostgreSQL 17 主从集群。两个数据库 Pod 分别使用 5Gi Longhorn 卷。应用仅取得自己的数据库账号。控制面单副本升级期间会短暂中断。增加副本前需要部署共享 Redis 并验证跨 Pod 的 Runner 路由。
- 云电脑使用 `vbot-sandboxes` 中的普通 Linux amd64 Pod。此方案为容器级隔离，没有启用 Kata、KubeVirt 或宿主机 Docker socket。按用户分配 5Gi 工作卷，仅 `/workspace` 持久化。启动时等待 Runner 注册，默认最长 3 分钟。休眠删除 Pod 并保留工作卷。**销毁会删除工作卷及其中的数据。**
- 沙箱命名空间启用 Restricted Pod Security，默认服务账号无令牌挂载。控制面服务账号仅在该命名空间拥有创建和删除 Pod、PVC 的权限。初始上限为 10 个同时运行的 Pod、20 个工作卷和 100Gi 存储，可调整 [isolation.yaml](isolation.yaml)。
- 集群 CNI 必须执行 NetworkPolicy。沙箱禁止入站，允许访问集群 DNS、控制面 8787 和经过地址过滤的 IPv4 HTTPS。若使用 NodeLocal DNS，请按实际 DNS 配置调整策略并验证。控制面与 Runner 间走集群内 WebSocket，需要链路加密时在集群网络层启用并验证加密。
- 不会自动搬运本机 SQLite、模型密钥、代理地址或开发账号。平台模型可通过独立 Secret 配置 `llm_provider`、`llm_base_url`、`api_key`，在站点 values 中用 `modelSecret` 指定名称。用户也可在开放登录后配置个人模型。

## 初始化

以下命令从 `vbot-deploy` 根目录执行。先核对目标上下文、命名空间归属、Longhorn 和 Postgres Operator。不要在相同命名空间叠加旧版 `k8s/vbot-stack.yaml`。

```bash
export CTX='your-kubectl-context'
kubectl --context "$CTX" apply --server-side -f k8s/office/namespaces.yaml
kubectl --context "$CTX" apply --server-side -f k8s/office/isolation.yaml
kubectl --context "$CTX" apply --server-side -f k8s/office/postgres.yaml
./scripts/init-office-secrets.sh "$CTX"
```

初始化脚本首次创建 `vbot-controld-secrets`，重跑会保留原值。应安全备份数据库和 Vault 密钥。两个命名空间各自需要一个名为 `vbot-pull` 的 `kubernetes.io/dockerconfigjson` Secret，仅授权拉取对应的私有镜像。建议由已有的密钥管理系统分别下发。推送账号只用于构建端。

## 构建和发布

同级检出 `vbot-controld`、`vbot-app`、`vbot-hub`，使用符合各仓要求的 Go、Node、pnpm、Docker BuildKit。脚本仅传输构建后的内容，包含当前工作树中的管理界面及正式登录策略。机器镜像的 Rust Runner 按 `versions.yaml` 下载并校验。需要基础镜像代理时，可用 `MACHINE_BASE` 指向受信任的 Debian bookworm-slim 缓存，用 `CA_IMAGE` 指向带 CA 证书包的构建机架构镜像。

```bash
export IMAGE_PREFIX='registry.example.org/private-project/vbot'
export TAG="office-$(date -u +%Y%m%d%H%M%S)"
./scripts/build-images.sh
./scripts/build-machine.sh
for image in controld hub machine; do
  docker push "$IMAGE_PREFIX/$image:$TAG" || exit 1
done
./scripts/rollout-office.sh "$CTX"
```

使用不可变的新标签。脚本校验拉取凭据类型、数据库和隔离策略，以 Helm 渲染，执行服务端 dry-run，再通过 kubectl server-side apply 发布。只更新应用和 Service，保留数据库与用户工作卷。旧 Runner 在下次启动时使用新镜像。回退前请验证数据库兼容性，再以旧版本的三个镜像标签和对应配置重新执行发布脚本。

## 验收与后续 IAM 接入

```bash
kubectl --context "$CTX" -n vbot-system get pods,svc,endpointslices
kubectl --context "$CTX" -n vbot-system port-forward --address 127.0.0.1 svc/vbot-controld 18788:8787
```

在另一终端运行 `./scripts/check-office.sh 18788`。它验证健康检查、管理深链、静态资源、沙箱开关、登录关闭以及匿名管理请求被拒绝。运行 `./scripts/check-workspace.sh "$CTX" "$IMAGE_PREFIX/machine:$TAG"` 可以验证非 root 沙箱卷跨 Pod 读写。脚本只删除自己创建的测试资源。

获得 IAM 接入授权后，注册站点 HTTPS 源地址下的 `/auth/callback`，在 `vbot-system` 创建专用 `vbot-oidc` Secret，提供 `client_id`、`client_secret` 和按需提供的 `admin_users`（逗号分隔的受控账号 ID 或邮箱）。在独立站点 values 文件设置 `organization`、`iam.enabled=true`、`iam.issuer`、`iam.origin`，通过 `VALUES_FILE` 传给发布脚本。外部网关须另行配置 HTTPS、WebSocket 升级和同源路由，禁止公开 `/internal/`。保留密码登录关闭。用真实普通成员与授权管理员分别验证权限，再在管理页面验证启动、Runner 在线、休眠与文件恢复。
