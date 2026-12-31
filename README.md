# K3cloud-native-proxy

云之家 → 公网 nginx → 星空内网原生移动审批页的「精确白名单反代」方案。

- 不改造星空（零二开、零数据库访问），星空继续负责审批流程、权限与业务规则。
- 不用 Node 中转服务、不发一次性令牌、不复刻审批页：云之家内嵌的仍是星空原生 `xmobile` / `mobile` 审批页。
- 公网 nginx 只放行云之家客户端实际用到的精确路径，其余一律 `444` 断开；上游只指向星空内网地址，不暴露给客户端。

## 拓扑

```
云之家 App / 数据中心地址
  http://<PUBLIC_DOMAIN>:5993/K3Cloud/...
        │  （网关只映射 5993）
        ▼
公网 nginx（<PROXY_LAN_IP>，新配置独立站点/端口）
  ├─ 白名单路径  → http://<UPSTREAM_IP>/k3cloud/...（星空内网 IIS）
  └─ 其他路径    → 444（或保留现有中转/业务）
        │
        ▼
星空内网 IIS（<UPSTREAM_IP>:80）
  /k3cloud/xmobile/*、/k3cloud/mobile/*、静态资源、Mobile3rdPort 接口
```

与旧中转（`<LEGACY_PROJECT_DIR>`，部署在 <OTHER_APP_A_HOST> `<LEGACY_DEPLOY_DIR>`）并行存在，互不影响；旧程序当前保持原样。

## 目录

| 路径 | 说明 |
| --- | --- |
| `deploy/nginx/sites/k3cloud-native-test.conf` | 测试端口 5994 的 server 块（不动 5993/8899） |
| `deploy/nginx/snippets/k3cloud-native-routes.conf` | 路径白名单（全部来自 IIS 8899 日志中云之家客户端真实请求） |
| `deploy/nginx/snippets/k3cloud-native-proxy.conf` | 上游反代、响应头处理、内网地址改写、限流 |
| `deploy/nginx/snippets/k3cloud-native-headers.conf` | 允许云之家 WebView/iframe 嵌入的响应头 |
| `scripts/verify.sh` | 冒烟验证（白名单/非白名单/响应头/地址改写） |
| `docs/路径白名单与证据.md` | 白名单逐条依据与统计 |
| `docs/方案设计与差异.md` | 与旧中转方案对比、风险与待验证项 |
| `docs/部署与回滚.md` | <PROXY_LAN_IP> 测试端口部署、真机验证、切 5993、回滚步骤 |

## 关键事实（2026-12-31 只读核对）

- 公网 nginx <PROXY_LAN_IP> 可直连星空内网 `http://<UPSTREAM_IP>/k3cloud/`（HTTP 200，约 20ms）；旧的 `<UPSTREAM_LEGACY_IP>:6688` 已不可达。
- 上游 `xmobile/index.html`、`mobile/k3cloud.html`、`xmobile/cloud.html` 均返回 200；`Host: <PUBLIC_DOMAIN>:5993` 可被上游接受。
- 上游统一下发 `X-Frame-Options: DENY`，反代层必须隐藏并重写为允许嵌入。
- 上游 `LoadData` 等响应中存在 `http://<UPSTREAM_IP>/k3cloud/` 形式的内网绝对地址，需 `sub_filter` 改写为公网地址。
- <PROXY_LAN_IP> 的 5993 与 8899 站点当前均处于 `# nc-off-proxy`（`return 444`）停用状态（nginx-console 于 2026-12-30 23:46 操作），新方案不改动这两处，先起 5994 测试端口验证。

## 下一步

1. 在 <PROXY_LAN_IP> 安装测试站点（5994）并 `nginx -t && reload`，用 `scripts/verify.sh` 验证白名单与响应头。
2. 用一张真实待办在 5994 验证原生页加载、免登、附件、审批提交（需用户配合触发待办；网关只映射 5993，手机端真机验证需切 5993 或临时映射）。
3. 验证通过后，再把白名单 location 合入 5993（替换原 `location /` 的中转/停用状态），真机复验；回滚用备份恢复。
