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
| `deploy/nginx/sites-available/default` | <PROXY_LAN_IP> `/etc/nginx/sites-available/default` 参考快照：5993 server 块内 4 条 `/K3cloud/` 标准代理 location（内联 `proxy_pass`），以及 `location / { return 444; }` |
| `deploy/nginx/snippets/k3cloud-native-proxy.conf` | 反代公共参数：方法限制、响应头处理、内网地址改写、限流（不含 `proxy_pass`） |
| `deploy/nginx/snippets/k3cloud-native-headers.conf` | 允许云之家 WebView/iframe 嵌入的响应头与统一 `Cache-Control: no-cache` |
| `deploy/nginx/conf.d/00-security.conf` | 全局安全配置：Host 白名单（P0-2）、UA 拦截、限流 zone、绿色圆点注入 map（K1）、`ticket=` 日志脱敏 `nc_access`（K10） |
| `scripts/verify.sh` | 冒烟验证（白名单/非白名单/响应头/地址改写/方法限制/圆点注入范围/Host 白名单/444 退出码判定） |
| `docs/路径白名单与证据.md` | 白名单逐条依据与统计 |
| `docs/方案设计与差异.md` | 与旧中转方案对比、风险与待验证项 |
| `docs/部署与回滚.md` | 5993 实际部署记录、备份/回滚、真机验证清单 |
| `docs/交叉验证安全审计报告.md` | 2026-12-31 交叉审计结论与 2027-01-01 修复状态逐项对照 |

## 关键事实（2026-12-31 只读核对 + 11:55 部署）

- 公网 nginx <PROXY_LAN_IP> 可直连星空内网 `http://<UPSTREAM_IP>:8899/k3cloud/`（HTTP 200，约 3~20ms）；旧的 `<UPSTREAM_LEGACY_IP>:6688` 已不可达。公网 8899 原为防火墙直接 DNAT 到 `<UPSTREAM_IP>:8899`，暴露面过大，现统一改为经 <PROXY_SHORT> 的 5993 白名单反代访问内网 `<UPSTREAM_IP>:8899`。
- 上游 `xmobile/index.html`、`mobile/k3cloud.html`、`xmobile/cloud.html` 均返回 200；上游接受任意合法 Host（实测 `<PUBLIC_DOMAIN>:5993`、`127.0.0.1:5994`、`<UPSTREAM_IP>` 均 200）。
- 上游统一下发 `X-Frame-Options: DENY` 及自带的 `X-Content-Type-Options`/`X-XSS-Protection`/`Referrer-Policy`，反代层统一隐藏后由 `k3cloud-native-headers.conf` 下发一套（`X-Frame-Options: ALLOWALL`）。
- 上游 `LoadData` 等响应中存在 `http://<UPSTREAM_IP>/k3cloud/` 形式的内网绝对地址，需 `sub_filter` 改写为公网地址。
- 网关只映射 5993，因此未使用 5994 测试站点。2026-12-31 下午已将白名单改造为 **4 条标准可管理代理 location**，直接写在 5993 server 块内（扩展名/敏感路径正则**之前**），每条 location 内联 `proxy_pass http://<UPSTREAM_IP>:8899;` 并 `include /etc/nginx/snippets/k3cloud-native-proxy.conf;`；nginx-console「反向代理（内网端口）」可识别并逐条关闭/启用/编辑/删除。
- 原 `/etc/nginx/snippets/k3cloud-native-routes.conf` 已删除（内容并入上述 4 条 location）；<PROXY_LAN_IP> 上 8899 server 块及 `proxy_pass` 相关配置已全部剔除；白名单之外的路径（含根路径 `/`）统一由 `location / { return 444; }` 静默断开。
- 2026-12-31 15:00 改造后 `scripts/verify.sh http://127.0.0.1:5993` 结果 **RESULT: PASS**（白名单 16 项、非白名单 5 项、响应头/地址改写、DELETE 方法限制全部通过）。
- 8899 公网 DNAT 映射暂未撤销（用户决定：反代验证稳定后再撤）；公网 `<PUBLIC_DOMAIN>:8899` 目前仍直连内网 IIS（P0-1 是当前剩余暴露面）。
- 2027-01-01 安全加固：Host 白名单（非白名单 Host 返回 400）、绿色圆点仅注入 HTML 页面且脚本改为一次性重试、location 级错误页补齐（400/401/403/405/429 + 5xx）、`ticket=` 访问日志脱敏为 `REDACTED`、统一 `Cache-Control: no-cache` 并隐藏上游 `ETag/Last-Modified/Expires/Cache-Control`；`scripts/verify.sh` 修正 444 判定（仅接受 curl rc 52/56）并新增 Host 白名单、圆点注入范围与目录穿越用例。详见 `docs/交叉验证安全审计报告.md`「修复状态」一节。

## 下一步

1. 用一张真实待办在云之家真机验证：原生页加载、免登（`ticket`）、表单/明细、附件、审批通过/驳回/终止、Cookie。
2. 观察 `/var/log/nginx/plm-web.access.log` 与 `/var/log/nginx/k3cloud-native.access.log` 的 444 记录，确认无正常路径误杀后再补白名单。
3. 验证稳定后，与用户确认是否清理 8899 公网映射、停用 <OTHER_APP_A_HOST> 旧中转。
