#!/usr/bin/env bash
# 遥指 APK 一键打包脚本（对应《09 构建与打包手册》§3.1）
#
# 用法：
#   scripts/package_apk.sh              # 输出目录取仓库根 .release-dir
#   scripts/package_apk.sh /某/目录      # 显式指定本次输出目录
#
# 约定：
#   - .release-dir 含本机路径，已加入 .gitignore，绝不入库（《08》§1 红线）
#   - 产物命名 yaozhi-<版本>-<时间戳>-android.apk，附 .sha256 校验文件
#   - apps/tv_helper 工程就绪后自动纳入（当前仅客户端）
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_DIR="$REPO_ROOT/apps/remote"

OUT_DIR="${1:-}"
if [ -z "$OUT_DIR" ]; then
  CFG="$REPO_ROOT/.release-dir"
  if [ ! -f "$CFG" ]; then
    echo "✗ 未指定输出目录，且缺少 $CFG" >&2
    echo "  用法: $0 [输出目录]，或在仓库根创建 .release-dir 写入默认输出目录" >&2
    exit 1
  fi
  OUT_DIR="$(head -n1 "$CFG")"
fi
mkdir -p "$OUT_DIR"

VERSION="$(grep -m1 '^version:' "$APP_DIR/pubspec.yaml" | awk '{print $2}' | cut -d+ -f1)"
STAMP="$(date +%Y%m%d-%H%M)"

echo "▶ 构建客户端 release APK（版本 $VERSION）"
( cd "$APP_DIR" && flutter build apk --release )

SRC="$APP_DIR/build/app/outputs/flutter-apk/app-release.apk"
OUT="$OUT_DIR/yaozhi-${VERSION}-${STAMP}-android.apk"
cp "$SRC" "$OUT"
sha256sum "$OUT" > "$OUT.sha256"

if [ -d "$REPO_ROOT/apps/tv_helper" ]; then
  echo "▶ 构建接收端 release APK"
  ( cd "$REPO_ROOT/apps/tv_helper" && ./gradlew -q assembleRelease )
  HELPER_SRC="$REPO_ROOT/apps/tv_helper/app/build/outputs/apk/release/app-release.apk"
  HELPER_OUT="$OUT_DIR/yaozhi-helper-${VERSION}-${STAMP}.apk"
  cp "$HELPER_SRC" "$HELPER_OUT"
  sha256sum "$HELPER_OUT" > "$HELPER_OUT.sha256"
else
  echo "▷ 接收端工程未创建，跳过（apps/tv_helper）"
fi

echo "✓ 打包完成"
ls -lh "$OUT" "$OUT.sha256" | awk '{print "  ", $NF, "("$5")"}'
echo "  输出目录：$OUT_DIR"
