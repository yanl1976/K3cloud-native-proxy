#!/usr/bin/env bash
# 将 deploy/nginx 下的脱敏模板（{{PLACEHOLDER}}）渲染到 dist/nginx
# 用法：bash scripts/render-config.sh [变量文件路径]
# 变量文件默认 deploy/deploy.env（已在 .gitignore 中忽略，模板见 deploy/deploy.env.example）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENV_FILE="${1:-$ROOT/deploy/deploy.env}"
SRC_DIR="$ROOT/deploy/nginx"
OUT_DIR="$ROOT/dist/nginx"

if [ ! -f "$ENV_FILE" ]; then
  echo "缺少变量文件：$ENV_FILE" >&2
  echo "请复制 deploy/deploy.env.example 为 deploy/deploy.env 并填入真实取值" >&2
  exit 1
fi

declare -A VARS=()
while IFS= read -r line || [ -n "$line" ]; do
  line="${line%$'\r'}"
  case "$line" in
    ''|'#'*) continue ;;
  esac
  key="${line%%=*}"
  val="${line#*=}"
  [ -n "$key" ] && VARS["$key"]="$val"
done < "$ENV_FILE"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"
missing=0

while IFS= read -r -d '' f; do
  rel="${f#"$SRC_DIR"/}"
  out="$OUT_DIR/$rel"
  mkdir -p "$(dirname "$out")"
  content="$(cat "$f"; printf x)"
  content="${content%x}"
  while IFS= read -r key; do
    [ -z "$key" ] && continue
    token="{{$key}}"
    if [[ "$content" == *"$token"* ]]; then
      val="${VARS[$key]:-}"
      if [ -z "$val" ]; then
        echo "缺少变量：$key（$rel）" >&2
        missing=1
        continue
      fi
      content="${content//"$token"/$val}"
    fi
  done < <(grep -o '{{[A-Z0-9_]*}}' "$f" | sed 's/[{}]//g' | sort -u)
  if [[ "$content" =~ \{\{[A-Z0-9_]+\}\} ]]; then
    echo "仍有未替换占位符：$rel" >&2
    missing=1
  fi
  printf '%s' "$content" > "$out"
done < <(find "$SRC_DIR" -type f -print0)

if [ "$missing" -ne 0 ]; then
  echo "渲染失败：存在未替换占位符，请检查 $ENV_FILE" >&2
  exit 1
fi

echo "已渲染到 $OUT_DIR"
(cd "$OUT_DIR" && find . -type f | sort | while IFS= read -r f; do md5sum "$f"; done)
