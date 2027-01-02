#!/usr/bin/env bash
# 星空原生审批页 nginx 反代 —— 冒烟验证
# 用法：bash scripts/verify.sh http://127.0.0.1:5993
# 可选环境变量：
#   VERIFY_PUBLIC_HOST  业务域名 Host（形如 host 或 host:5993），用于「业务域名 Host 放行」用例；
#                       未设置时尝试从本机 /etc/nginx/conf.d/00-security.conf 的 Host 白名单自动读取，
#                       仍无法确定则跳过该用例。真实域名不写入仓库。
set -u

BASE="${1:-http://127.0.0.1:5993}"
FAIL=0

check_status() {
  local desc="$1" path="$2" expect="$3" method="${4:-GET}"
  local code rc
  if [ "$method" = "POST" ]; then
    # IIS 对没有 Content-Length 的 POST 返回 411，必须用 -d '' 带上空 body
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 -X POST -d '' "$BASE$path" 2>/dev/null); rc=$?
  else
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 -X "$method" "$BASE$path" 2>/dev/null); rc=$?
  fi
  # 444 是 nginx 直接断开连接：curl 记录 code=000 且退出码为接收阶段被
  # 断开（实测 curl 8.5 为 52 或 56），不能把超时(28)/连接失败(7) 等异常
  # 也当成 444 通过（审计 K7）。
  local ok=0
  if [ "$expect" = "444" ]; then
    [ "$code" = "000" ] && { [ "$rc" = "52" ] || [ "$rc" = "56" ]; } && ok=1
  else
    [ "$code" = "$expect" ] && [ "$rc" = "0" ] && ok=1
  fi
  if [ "$ok" = "1" ]; then
    echo "[PASS] $desc ($method $path -> $code rc=$rc)"
  else
    echo "[FAIL] $desc ($method $path -> $code rc=$rc, expect $expect)"
    FAIL=1
  fi
}

check_host() {
  local desc="$1" host="$2" path="$3" expect="$4"
  local code rc
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 -H "Host: $host" "$BASE$path" 2>/dev/null); rc=$?
  if [ "$expect" = "444" ]; then
    if [ "$code" = "000" ] && { [ "$rc" = "52" ] || [ "$rc" = "56" ]; }; then
      echo "[PASS] $desc (Host: $host -> 444)"
    else
      echo "[FAIL] $desc (Host: $host -> $code rc=$rc, expect 444)"; FAIL=1
    fi
  elif [ "$code" = "$expect" ] && [ "$rc" = "0" ]; then
    echo "[PASS] $desc (Host: $host -> $code)"
  else
    echo "[FAIL] $desc (Host: $host -> $code rc=$rc, expect $expect)"; FAIL=1
  fi
}

check_post_json() {
  local desc="$1" path="$2" payload="$3" needle="$4"
  local code body
  code=$(curl -sS -o /tmp/k3native_post.$$ -w '%{http_code}' --max-time 8 -X POST -H 'Content-Type: application/json' -d "$payload" "$BASE$path" 2>/dev/null)
  body=$(cat /tmp/k3native_post.$$ 2>/dev/null)
  rm -f /tmp/k3native_post.$$
  if [ "$code" = "200" ] && echo "$body" | grep -q "$needle"; then
    echo "[PASS] $desc (POST $path -> 200, body 含 $needle)"
  else
    echo "[FAIL] $desc (POST $path -> $code, body 缺 $needle)"
    FAIL=1
  fi
}

check_headers_and_body() {
  local path="$1"
  local hdr body
  hdr=$(curl -s -D - -o /tmp/k3native_body.$$ --max-time 8 "$BASE$path" 2>/dev/null)
  body=$(cat /tmp/k3native_body.$$ 2>/dev/null)
  rm -f /tmp/k3native_body.$$
  if echo "$hdr" | grep -qi '^X-Frame-Options: ALLOWALL'; then
    echo "[PASS] $path 响应头 X-Frame-Options: ALLOWALL"
  else
    echo "[FAIL] $path 缺少 X-Frame-Options: ALLOWALL"; echo "$hdr" | head -20; FAIL=1
  fi
  if echo "$hdr" | grep -qi '^X-Frame-Options: DENY'; then
    echo "[FAIL] $path 仍含上游 X-Frame-Options: DENY"; FAIL=1
  fi
  if echo "$hdr" | grep -qi '^Content-Security-Policy:.*frame-ancestors'; then
    echo "[PASS] $path 含 CSP frame-ancestors"
  else
    echo "[FAIL] $path 缺少 CSP frame-ancestors"; FAIL=1
  fi
  if echo "$hdr" | grep -qi '^Server:'; then
    echo "[FAIL] $path 仍含 Server 响应头"; echo "$hdr" | grep -i '^Server:'; FAIL=1
  else
    echo "[PASS] $path 无 Server 响应头"
  fi
  if echo "$body" | grep -Eq '([^0-9]|^)(10\.|192\.168\.|198\.168\.|172\.(1[6-9]|2[0-9]|3[01])\.)[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}'; then
    echo "[FAIL] $path 响应体仍含内网地址"; FAIL=1
  else
    echo "[PASS] $path 响应体无内网地址"
  fi
}

echo "== 白名单路径应可达 =="
check_status "xmobile 入口"        "/K3Cloud/xmobile/index.html" "200"
check_status "旧框架入口"          "/K3Cloud/mobile/k3cloud.html?entryrole=XT" "200"
check_status "cloud.html"          "/K3Cloud/xmobile/cloud.html" "200"
check_status "旧框架表单页(aspx)"  "/K3Cloud/mobile/dForm.aspx" "302"
check_status "静态 JS"             "/K3Cloud/xmobile/static/js/app.js" "200"
check_status "公共 mobile JS"      "/K3Cloud/js/mobile/jquery/jquery.min.js" "200"
check_status "Mobile3rdPort 登录态" "/K3Cloud/Kingdee.BOS.Web.HTML.Mobile.Mobile3rdPort.IsLoginVaildCookieTip,Kingdee.BOS.Web.HTML.kdma" "200"
check_status "xmobile handler(POST)" "/K3Cloud/xmobile/XMobileHandler.ashx" "200" "POST"
check_status "xmobile common handler" "/K3Cloud/xmobile/XMobileCommonHandler.ashx" "200"
check_post_json "登录页 登录语言列表" "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.Account.AccountService.GetDataCenterLoginLanguages.common.kdsvc" '{"dbId":"","clientLCName":"zh-CN"}' "LocaleId"
check_status "登录页 数据中心列表(MCService)" "/K3Cloud/Kingdee.BOS.WebApi.ServicesStub.MCService.GetDataCenterList.common.kdsvc" "200"
check_status "云之家数据中心检索(AccountService)" "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.Account.AccountService.GetDataCenterList.common.kdsvc" "200"
check_status "云之家校验 GetProductVersion" "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.DataCenterService.GetProductVersion.common.kdsvc" "200"
check_status "云之家校验 GetProductEdition" "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.DataCenterService.GetProductEdition.common.kdsvc" "200"
check_status "云之家校验 ValidateUser" "/K3Cloud/Kingdee.BOS.WebApi.ServicesStub.AuthService.ValidateUser.common.kdsvc" "200"
check_status "云之家校验 InitLightAppConfig" "/K3Cloud/Kingdee.K3.Mobile.WebApi.ServicesStub.Services.LightAppMsgService.InitLightAppConfig.common.kdsvc" "200"

echo "== 非白名单路径应断开(444/000) =="
check_status "根路径"              "/" "444"
check_status "K3Cloud 根"          "/K3Cloud/" "444"
check_status "WebAPI kdsvc"        "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.DynamicForm.DynamicFormService.Call.common.kdsvc" "444"
check_status "K3CloudApp"          "/K3CloudApp/" "444"
check_status "历史接口路径 health" "/api/health" "444"

echo "== 响应头与地址改写 =="
check_headers_and_body "/K3Cloud/xmobile/index.html"
check_headers_and_body "/K3Cloud/mobile/k3cloud.html?entryrole=XT"

echo "== 辨识标识注入范围（K1） =="
BODY_HTML=$(curl -s --max-time 8 "$BASE/K3Cloud/xmobile/index.html" 2>/dev/null)
BODY_JS=$(curl -s --max-time 8 "$BASE/K3Cloud/xmobile/static/js/app.js" 2>/dev/null)
if echo "$BODY_HTML" | grep -q 'nc5993badge'; then
  echo "[PASS] HTML 入口含绿色圆点标识"
else
  echo "[FAIL] HTML 入口缺少绿色圆点标识"; FAIL=1
fi
if echo "$BODY_JS" | grep -q 'nc5993badge'; then
  echo "[FAIL] JS 响应被注入了绿色圆点标识"; FAIL=1
else
  echo "[PASS] JS 响应未注入圆点标识"
fi

echo "== Host 白名单（P0-2） =="
PUBLIC_HOST="${VERIFY_PUBLIC_HOST:-}"
if [ -z "$PUBLIC_HOST" ] && [ -r /etc/nginx/conf.d/00-security.conf ]; then
  PUBLIC_HOST=$(awk '
    /map \$http_host \$nc_bad_host/ { f=1; next }
    f && /^}/ { exit }
    f && $2 == "0;" {
      h = $1
      gsub(/"/, "", h)
      if (h != "" && h !~ /^(127\.|localhost|\[::1\])/) { print h; exit }
    }' /etc/nginx/conf.d/00-security.conf 2>/dev/null)
fi
if [ -n "$PUBLIC_HOST" ]; then
  check_host "业务域名 Host 放行" "$PUBLIC_HOST" "/K3Cloud/xmobile/index.html" "200"
else
  echo "[SKIP] 业务域名 Host 放行（未设置 VERIFY_PUBLIC_HOST，且本机无 Host 白名单可读取）"
fi
check_host "本机调试 Host 放行" "127.0.0.1:5993" "/K3Cloud/xmobile/index.html" "200"
check_host "任意域名 Host 拒绝" "evil.test:5993" "/K3Cloud/xmobile/index.html" "400"
check_host "非法字符 Host 拒绝" 'evil"host:5993' "/K3Cloud/xmobile/index.html" "400"

echo "== 方法限制 =="
check_status "DELETE 应断开"       "/K3Cloud/xmobile/index.html" "444" "DELETE"

echo "== 非白名单路径补充 =="
check_status "非白名单 kdsvc POST" "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.DynamicForm.DynamicFormService.Call.common.kdsvc" "444" "POST"
check_status "编码目录穿越"        "/K3Cloud/%2e%2e/" "444"

echo "== 请求特征过滤（2027-01-02 阶段1） =="
check_status "敏感文件名 web.config"   "/K3Cloud/xmobile/web.config" "444"
check_status "敏感文件名 .env"         "/K3Cloud/xmobile/.env" "444"
check_status "备份文件名 index.html.bak" "/K3Cloud/xmobile/index.html.bak" "444"
check_status "未知扩展名 k3cloud.htmlX"  "/K3Cloud/mobile/k3cloud.htmlX" "444"
check_status "目录路径(无文件名)"       "/K3Cloud/xmobile/" "444"
check_status "静态资源 POST 拒绝"       "/K3Cloud/xmobile/static/js/app.js" "444" "POST"
check_status "PUT 方法拒绝"             "/K3Cloud/xmobile/index.html" "444" "PUT"
check_status "PDF 文档扩展名放行(到上游)" "/K3Cloud/mobile/__verify_missing__.pdf" "404"
check_status "Word 文档扩展名放行(到上游)" "/K3cloud/xmobile/__verify_missing__.docx" "404"
check_status "PDF 附件 POST 拒绝"       "/K3Cloud/mobile/__verify_missing__.pdf" "444" "POST"

if [ "$FAIL" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
