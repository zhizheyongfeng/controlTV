#!/usr/bin/env bash
# 遥指 · Phase 0 Spike S1 预检脚本
# 用途：对任意安卓电视（原生或国产 ROM）通过 adb 采集注入可行性数据，
#       产出《04 TV端接收端设计》§2 ROM 差异表所需字段。
# 用法：
#   1) 电视开启开发者选项 + USB 调试（或无线调试）
#   2) ./scripts/tv_precheck.sh [serial 或 ip:port]
#      - 参数为 ip:port 时会自动 adb connect
#   3) 把终端输出整段回传给开发侧，回填 ROM 差异表
# 输出：stdout 人读报告（markdown 代码块），不写任何文件到电视。
set -uo pipefail

DEV="${1:-}"
ADB="${ADB:-adb}"
if [[ "$DEV" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+(:[0-9]+)?$ ]]; then
  echo "## adb connect $DEV"
  "$ADB" connect "$DEV" >/dev/null 2>&1
  DEV="-s $DEV"
fi

run() { "$ADB" $DEV shell "$@" 2>/dev/null | tr -d '\r'; }
gp()  { run getprop "$1"; }

echo "════════════════════════════════════════════════════"
echo "## 遥指 S1 电视预检报告  $(date '+%F %T')"
echo "════════════════════════════════════════════════════"

echo
echo "### 1. 设备标识"
for p in ro.product.brand ro.product.model ro.product.device \
         ro.build.version.release ro.build.version.sdk \
         ro.build.display.id ro.build.fingerprint; do
  echo "- $p = $(gp "$p")"
done
echo "- MIUI/定制 ROM 痕迹: $(gp ro.miui.ui.version.name) / $(gp ro.build.version.emui) / $(gp ro.oplus.version.release)"

echo
echo "### 2. adbd 与无线调试"
echo "- service.adb.tcp.port = $(gp service.adb.tcp.port)"
echo "- persist.adb.tcp.port = $(gp persist.adb.tcp.port)"
echo "- init.svc.adbd       = $(gp init.svc.adbd)"
echo "- USB 配置            = $(gp persist.sys.usb.config)"
echo "- 当前连接方式: $("$ADB" $DEV shell-echo 2>/dev/null || echo '已连接（见上方 adb connect 结果）')"

echo
echo "### 3. 无障碍服务路径（注入策略 A/A' 关键）"
echo "- enabled_accessibility_services = $(run settings get secure enabled_accessibility_services)"
echo "- accessibility_enabled           = $(run settings get secure accessibility_enabled)"
echo "- dumpsys accessibility 头部:"
run dumpsys accessibility 2>/dev/null | head -n 8 | sed 's/^/    /'

echo
echo "### 4. input/keyevent 注入路径（策略 B 前置）"
echo "- input 命令: $(run which input)"
echo "- 自测: input keyevent DPAD_UP ..."
if run input keyevent 19 2>/dev/null; then
  echo "  ✓ KEYCODE_DPAD_UP 注入成功（电视屏幕应有一次焦点上移）"
else
  echo "  ✗ input 注入失败"
fi

echo
echo "### 5. 侧载与自启环境（tv_helper 安装面）"
echo "- install_non_market_apps = $(run settings get secure install_non_market_apps)"
echo "- 未知来源 pkg: $(run settings get secure verifier_verify_adb_installs)"
echo "- 已装包总数: $(run pm list packages | wc -l)"
echo "- 前台服务/自启限制: Android $(gp ro.build.version.sdk)（31+ 需 EXPORTED 显式声明）"

echo
echo "### 6. 延迟粗测（adb keyevent 通道，B1 路径预估）"
echo "- 参考法: 手机端 120fps 录屏，对比 adb 发送时刻与电视画面变化"
T0=$(date +%s%N); run input keyevent 23 >/dev/null 2>&1; T1=$(date +%s%N)
echo "  - adb shell input keyevent(OK) 单次耗时: $(( (T1-T0)/1000000 )) ms（含 adb 往返，上限参考）"

echo
echo "### 7. 网络环境"
echo "- wlan0 IP: $(run ip -f inet addr show wlan0 | awk '/inet /{print $2}')"
echo "- IPv6: $(run ip -6 addr show wlan0 | awk '/inet6 .*global/{print $2}' | head -n 1)"
echo "- mDNS 守护: $(run getprop init.svc.mdnsd 2>/dev/null || run ps -A 2>/dev/null | grep -c mdns)"

echo
echo "════════════════════════════════════════════════════"
echo "回传以上全部内容即可；电视端无需安装任何东西。"
