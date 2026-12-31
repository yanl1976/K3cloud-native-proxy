#!/usr/bin/env bash
# 星空原生审批页 nginx 反代 —— 冒烟验证
# 用法：bash scripts/verify.sh http://127.0.0.1:5994
set -u

BASE="${1:-http://127.0.0.1:5994}"
FAIL=0

check_status() {
  local desc="$1" path="$2" expect="$3" method="${4:-GET}"
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 -X "$method" "$BASE$path" 2>/dev/null)
  # 444 会直接断连，curl 状态码记为 000
  if [ "$code" = "$expect" ] || { [ "$expect" = "444" ] && [ "$code" = "000" ]; }; then
    echo "[PASS] $desc ($method $path -> $code)"
  else
    echo "[FAIL] $desc ($method $path -> $code, expect $expect)"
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
  if echo "$body" | grep -q '<UPSTREAM_IP>'; then
    echo "[FAIL] $path 响应体仍含内网地址 <UPSTREAM_IP>"; FAIL=1
  else
    echo "[PASS] $path 响应体无内网地址 <UPSTREAM_IP>"
  fi
}

echo "== 白名单路径应可达 =="
check_status "xmobile 入口"        "/K3Cloud/xmobile/index.html" "200"
check_status "旧框架入口"          "/K3Cloud/mobile/k3cloud.html?entryrole=XT" "200"
check_status "cloud.html"          "/K3Cloud/xmobile/cloud.html" "200"
check_status "静态 JS"             "/K3Cloud/xmobile/static/js/app.js" "200"
check_status "公共 mobile JS"      "/K3Cloud/js/mobile/jquery/jquery.min.js" "200"
check_status "Mobile3rdPort 登录态" "/K3Cloud/Kingdee.BOS.Web.HTML.Mobile.Mobile3rdPort.IsLoginVaildCookieTip,Kingdee.BOS.Web.HTML.kdma" "200"
check_status "xmobile handler(POST)" "/K3Cloud/xmobile/XMobileHandler.ashx" "200" "POST"

echo "== 非白名单路径应断开(444/000) =="
check_status "根路径"              "/" "444"
check_status "K3Cloud 根"          "/K3Cloud/" "444"
check_status "WebAPI kdsvc"        "/K3Cloud/Kingdee.BOS.ServiceFacade.ServicesStub.DynamicForm.DynamicFormService.Call.common.kdsvc" "444"
check_status "K3CloudApp"          "/K3CloudApp/" "444"
check_status "旧中转 health"       "/api/health" "444"

echo "== 响应头与地址改写 =="
check_headers_and_body "/K3Cloud/xmobile/index.html"
check_headers_and_body "/K3Cloud/mobile/k3cloud.html?entryrole=XT"

echo "== 方法限制 =="
check_status "DELETE 应断开"       "/K3Cloud/xmobile/index.html" "444" "DELETE"

if [ "$FAIL" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
