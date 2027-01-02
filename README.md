# K3cloud-native-proxy

云之家 → 公网 nginx（5993）→ 星空内网原生移动审批页（IIS）的「精确白名单反代」方案。

- 不改造星空（零二开、零数据库访问），审批流程、权限与业务规则仍由星空负责。
- 不复刻审批页、不发一次性令牌：云之家内嵌的仍是星空原生 `xmobile` / `mobile` 审批页。
- 公网 nginx 只放行云之家客户端实际用到的路径与请求形状，其余一律 `444` 断开；上游只指向星空内网地址，不暴露给客户端。
- 本仓库的文档与配置模板不写真实域名和内外网地址，统一使用占位符；真实取值只保存在本机 `deploy/deploy.env`（不入库）。

## 拓扑

```
云之家 App / 数据中心地址
  http://<PUBLIC_DOMAIN>:5993/K3Cloud/...
        │  （网关只映射 5993，其他端口不可用）
        ▼
公网 nginx（<PROXY_LAN_IP>，5993 站点 /etc/nginx/sites-available/default）
  ├─ 白名单路径  → http://<UPSTREAM_IP>:8899/k3cloud/...（星空内网 IIS）
  └─ 其他路径    → 444（或保留的既有业务）
        │
        ▼
星空内网 IIS（<UPSTREAM_IP>:8899）
  /k3cloud/xmobile/*、/k3cloud/mobile/*、静态资源、Mobile3rdPort 接口
```

## 目录

| 路径 | 说明 |
| --- | --- |
| `deploy/nginx/sites-available/default` | 5993 站点完整参考模板：4 条 `/K3cloud/` 标准代理 location（内联 `proxy_pass`）、请求过滤入口、观察日志、`location / { return 444; }` 等 |
| `deploy/nginx/conf.d/00-security.conf` | 全局安全配置：Host 白名单（P0-2）、UA 黑名单、限流 zone、圆点注入 map（K1）、`ticket=` 日志脱敏 `nc_access`（K10） |
| `deploy/nginx/conf.d/01-request-filter.conf` | 请求特征过滤 http 级 map：目录前缀范围、扩展名白名单（含 PDF/Office 附件）、静态只读方法、汇总判定 |
| `deploy/nginx/snippets/5993-request-filter.conf` | 5993 server 入口：命中过滤即 `444` |
| `deploy/nginx/snippets/k3cloud-native-proxy.conf` | 反代公共参数：方法限制、隐藏上游头、`sub_filter`/`proxy_redirect` 内网地址改写、圆点注入、`Cache-Control: no-cache`、限流、location 级错误页（不含 `proxy_pass`） |
| `deploy/nginx/snippets/k3cloud-native-headers.conf` | 允许云之家 WebView/iframe 嵌入的响应头（`X-Frame-Options: ALLOWALL` + CSP `frame-ancestors`）与统一 `Cache-Control: no-cache` |
| `deploy/deploy.env.example` | 占位符取值模板：复制为 `deploy/deploy.env` 填写真实值（`deploy.env` 已被 `.gitignore` 忽略，禁止提交） |
| `scripts/render-config.sh` | 将 `deploy/nginx` 模板中的 `{{PLACEHOLDER}}` 渲染到 `dist/nginx/` |
| `scripts/verify.sh` | 冒烟验证（白名单/非白名单/响应头/地址改写/方法限制/圆点注入范围/Host 白名单/请求过滤/444 退出码判定） |
| `docs/路径白名单与证据.md` | 白名单逐条依据与统计 |
| `docs/方案设计.md` | 方案目标、关键设计、安全边界与风险 |
| `docs/部署指南.md` | 独立部署手册：首次部署/全量重建、日常单文件变更、回滚与巡检、常见问题（可独立完成部署，不依赖其它文档） |
| `docs/部署与回滚.md` | 5993 历次实际部署记录、备份台账、真机验证清单（操作步骤见 `docs/部署指南.md`） |
| `docs/交叉验证安全审计报告.md` | 2026-12-31 交叉审计结论与 2027-01-01 修复状态逐项对照 |
| `docs/5993-请求特征过滤方案.md` | 5993 请求形状过滤方案与 2027-01-02 阶段 1 实施记录 |

## 当前防护要点（截至 2027-01-02）

- **路径白名单**：4 条 `/K3cloud/` 标准代理 location（页面入口 `xmobile/` `mobile/`、公共静态资源 `js/mobile/` `images/mobile|biz/`、两个 `.kdma` 接口、登录/云之家校验 `.kdsvc` 接口），必须位于扩展名/敏感路径正则 location **之前**；其余路径由 `location / { return 444; }` 静默断开。
- **方法收口**：5993 server 级仅允许 `GET/HEAD/POST/OPTIONS`；各代理 location 内保留同等限制作为二次防线；请求过滤对静态资源与附件文档仅允许 `GET/HEAD`。
- **请求形状过滤（阶段 1，2027-01-02）**：目录前缀内仅放行白名单扩展名（页面/接口/脚本样式/图片字体/音视频/JSON/附件文档 `pdf doc docx xls xlsx ppt pptx csv rtf odt ods odp wps et dps ofd`）；未列出的扩展名、无扩展名路径、静态资源非只读方法一律 `444`；命中记录到 `/var/log/nginx/5993-filter-observe.log`。
- **Host 白名单**：仅允许业务域名、公网 IP 及受控的本机/内网调试地址，其余 `400`。
- **响应头与地址改写**：隐藏上游 `X-Frame-Options: DENY` 与指纹头，统一下发 `ALLOWALL` + CSP `frame-ancestors`（云之家官方域名）；隐藏上游缓存头并统一 `Cache-Control: no-cache`；上游响应体/`Location` 中的内网绝对地址改写为当前访问入口；仅 HTML 页面入口注入现场辨识圆点。
- **日志脱敏**：访问日志使用 `nc_access` 格式，`ticket=` 值替换为 `REDACTED`。
- **上游暴露面**：原公网 8899 直连已封堵，仅反代主机可访问星空 IIS。
- 14 天实测日志结论：200 请求 Referer 99% 为 `-`，UA 含 PC 云之家/桌面浏览器/微信/空 UA，因此**不做 UA/Referer/Query 白名单**，只做路径形状收敛 + 方法收口。

## 占位符与本地渲染

仓库内 `deploy/nginx` 为脱敏模板（`{{NAME}}`），文档使用同名 `<NAME>` 写法：

| 占位符 | 含义 |
| --- | --- |
| `PUBLIC_DOMAIN` / `PUBLIC_IP` | 公网业务域名（不含协议与端口）/ 业务公网 IP |
| `PROXY_SHORT` | 反代主机简称（用于现场辨识标识 `X-K3Proxy` 与圆点 title） |
| `PROXY_LAN_IP` / `PROXY_LAN_IP_2` | 反代主机业务网段 IP / 与上游同网段的第二 IP |
| `GATEWAY_SNAT_IP` | 公网流量经网关 SNAT 后的源地址 |
| `UPSTREAM_IP` / `UPSTREAM_PORT` | 星空内网 IIS 地址 / 端口 |
| `OTHER_APP_A_HOST` / `OTHER_APP_B_HOST` / `OTHER_APP_LEGACY_PUBLIC_IP` | 同机其它业务的主机地址（仅随 5993 站点快照留存，不属本项目） |
| `OTHER_APP_B_HOST_ESC` / `OTHER_APP_LEGACY_PUBLIC_IP_ESC` | 同上地址在 nginx 正则中的点号转义写法 |
| `LAN_NET` | 业务网段（注释用） |

```bash
# 首次：填入真实取值（deploy.env 已被 .gitignore 忽略）
cp deploy/deploy.env.example deploy/deploy.env
# 渲染模板到 dist/nginx/
bash scripts/render-config.sh
# 目标机冒烟验证（在目标机本机运行时可省略 VERIFY_PUBLIC_HOST，
# 脚本会从 /etc/nginx/conf.d/00-security.conf 的 Host 白名单自动读取）
VERIFY_PUBLIC_HOST="<PUBLIC_DOMAIN>:5993" bash scripts/verify.sh http://127.0.0.1:5993
```

## 下一步

1. 用真实待办在云之家真机回归：原生页加载、免登（`ticket`）、表单/明细、附件预览与下载、审批通过/驳回/终止、退出重进；PC 云之家与桌面浏览器按业务允许范围同步验证。
2. 观察 `/var/log/nginx/5993-filter-observe.log` 1–3 天，确认无正常业务被误拦后，再评估是否去掉 `OPTIONS`、是否补充附件扩展名。
3. 证书就绪后为 5993 启用 HTTPS（规则可直接复用）。
4. 若上级网关可修改 NAT，建议直接删除公网 8899 端口映射，再评估移除主机防火墙的临时封堵规则。
