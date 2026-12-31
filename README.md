# K3cloud-native-proxy

云之家 → 公网 nginx → 星空内网原生移动审批页的「精确白名单反代」方案。

- 不改造星空（零二开、零数据库访问），星空继续负责审批流程、权限与业务规则。
- 不用 Node 中转服务、不发一次性令牌、不复刻审批页：云之家内嵌的仍是星空原生 `xmobile` / `mobile` 审批页。
- 公网 nginx 只放行云之家客户端实际用到的精确路径，其余一律 `444` 断开；上游只指向星空内网地址，不暴露给客户端。

## 拓扑

```
云之家 App / 数据中心地址
  http://<PUBLIC_DOMAIN>:5993/K3Cloud/...
        │  （网关只映射 5993，其他端口不可用）
        ▼
公网 nginx（<PROXY_LAN_IP>，5993 站点 /etc/nginx/sites-available/default）
  ├─ 白名单路径  → http://<UPSTREAM_IP>:8899/k3cloud/...（星空内网 IIS）
  └─ 其他路径    → 444（或保留现有中转/业务）
        │
        ▼
星空内网 IIS（<UPSTREAM_IP>:8899）
  /k3cloud/xmobile/*、/k3cloud/mobile/*、静态资源、Mobile3rdPort 接口
```

与旧中转（`<LEGACY_PROJECT_DIR>`，部署在 <OTHER_APP_A_HOST> `<LEGACY_DEPLOY_DIR>`）并行存在，互不影响；旧程序当前保持原样。

## 目录

| 路径 | 说明 |
| --- | --- |
| `deploy/nginx/snippets/k3cloud-native-routes.conf` | 路径白名单（全部来自 IIS 8899 日志中云之家客户端真实请求） |
| `deploy/nginx/snippets/k3cloud-native-proxy.conf` | 上游反代、方法限制、响应头处理、内网地址改写、限流 |
| `deploy/nginx/snippets/k3cloud-native-headers.conf` | 允许云之家 WebView/iframe 嵌入的响应头 |
| `scripts/verify.sh` | 冒烟验证（白名单/非白名单/响应头/地址改写/方法限制） |
| `docs/路径白名单与证据.md` | 白名单逐条依据与统计 |
| `docs/方案设计与差异.md` | 与旧中转方案对比、风险与待验证项 |
| `docs/部署与回滚.md` | 5993 实际部署记录、备份/回滚、真机验证清单 |

## 关键事实（2026-12-31 只读核对 + 11:55 部署）

- 公网 nginx <PROXY_LAN_IP> 可直连星空内网 `http://<UPSTREAM_IP>:8899/k3cloud/`（HTTP 200，约 3~20ms）；旧的 `<UPSTREAM_LEGACY_IP>:6688` 已不可达。公网 8899 原为防火墙直接 DNAT 到 `<UPSTREAM_IP>:8899`，暴露面过大，现统一改为经 <PROXY_SHORT> 的 5993 白名单反代访问内网 `<UPSTREAM_IP>:8899`。
- 上游 `xmobile/index.html`、`mobile/k3cloud.html`、`xmobile/cloud.html` 均返回 200；上游接受任意合法 Host（实测 `<PUBLIC_DOMAIN>:5993`、`127.0.0.1:5994`、`<UPSTREAM_IP>` 均 200）。
- 上游统一下发 `X-Frame-Options: DENY` 及自带的 `X-Content-Type-Options`/`X-XSS-Protection`/`Referrer-Policy`，反代层统一隐藏后由 `k3cloud-native-headers.conf` 下发一套（`X-Frame-Options: ALLOWALL`）。
- 上游 `LoadData` 等响应中存在 `http://<UPSTREAM_IP>/k3cloud/` 形式的内网绝对地址，需 `sub_filter` 改写为公网地址。
- 网关只映射 5993，因此未使用 5994 测试站点，直接在 5993 server 块内、扩展名/敏感路径正则**之前** `include /etc/nginx/snippets/k3cloud-native-routes.conf;`。
- 2026-12-31 11:55 已完成 5993 部署，原配置备份在 `/etc/nginx/sites-available/default.bak.k3native-20261231-115527`；`scripts/verify.sh http://127.0.0.1:5993` 全部 PASS。
- <PROXY_LAN_IP> 的 8899 站点仍处于 `# nc-off-proxy`（`return 444`）停用状态；但公网 `<PUBLIC_DOMAIN>:8899` 仍返回 200 且直出 IIS 响应头，说明网关 8899 映射并未指向 <PROXY_LAN_IP> 的 8899 站点（需另行在网关/星空侧确认）。

## 下一步

1. 用一张真实待办在云之家真机验证：原生页加载、免登（`ticket`）、表单/明细、附件、审批通过/驳回/终止、Cookie。
2. 观察 `/var/log/nginx/plm-web.access.log` 与 `/var/log/nginx/k3cloud-native.access.log` 的 444 记录，确认无正常路径误杀后再补白名单。
3. 验证稳定后，与用户确认是否清理 8899 公网映射、停用 <OTHER_APP_A_HOST> 旧中转。
