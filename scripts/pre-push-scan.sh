#!/usr/bin/env bash
# 推送前敏感信息扫描：阻止含敏感信息的内容进入远端
# 安装：cp scripts/pre-push-scan.sh .git/hooks/pre-push && chmod +x .git/hooks/pre-push
# 误报豁免（确认无害后）：ALLOW_SCAN_WARN=1 git push
set -euo pipefail

REMOTE="$1"
LOCAL_REF="${3:-}"   # 本地待推 ref
Z40=0000000000000000000000000000000000000000

if [ "$LOCAL_REF" = "$Z40" ]; then exit 0; fi   # 删除操作不扫
RANGE="${Z40}..${LOCAL_REF}"                    # 与远端已有内容的差集

PATTERNS=(
  '/home/[a-z0-9_.-]+/'
  'C:\\+Users\\+'
  '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.(com|cn|net|org|io|me)'
  '(?i)(password|passwd|secret|api[_-]?key|token)["'"'"' ]*[:=]'
)

hits=0
for p in "${PATTERNS[@]}"; do
  matches=$(git grep -nIE -- "${p}" "${RANGE}" -- 2>/dev/null || true)
  if [ -n "$matches" ]; then
    echo "⚠ 敏感信息扫描命中（模式: ${p}）"
    echo "$matches"
    hits=1
  fi
done

if [ "$hits" = 1 ]; then
  echo ""
  echo "推送已阻断。请修复以上内容后重试；确认误报可用: ALLOW_SCAN_WARN=1 git push"
  exit 1
fi

echo "✓ 敏感信息扫描通过"
exit 0
