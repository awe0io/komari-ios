#!/bin/bash
# 在模拟器里用演示数据（-demo）打开各个页面并截图，CI 用。
set -euo pipefail

APP="build/sim/Build/Products/Debug-iphonesimulator/Komari.app"
BUNDLE_ID="io.awe0.komari"
DEVICE_NAME="${DEVICE_NAME:-iPhone 17 Pro}"
OUT="build/screenshots"
mkdir -p "$OUT"

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
name = sys.argv[1]
devices = json.load(sys.stdin)["devices"]
exact, prefix, fallback = None, None, None
for runtime, items in devices.items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in items:
        if d["name"] == name and (exact is None or version > exact[0]):
            exact = (version, d["udid"])
        # 只写了开头（比如 “iPad Pro 13”）时用最新系统上名字对得上的那台
        if d["name"].startswith(name) and (prefix is None or (version, d["name"]) > prefix[0]):
            prefix = ((version, d["name"]), d["udid"])
        # 没有指定机型时，退而求其次用最新系统上的 iPhone Pro
        pro = re.fullmatch(r"iPhone (\d+) Pro", d["name"])
        if pro:
            key = (version, int(pro.group(1)))
            if fallback is None or key > fallback[0]:
                fallback = (key, d["udid"])
best = exact or prefix or fallback
print(best[1] if best else "")
' "$DEVICE_NAME")

if [ -z "$UDID" ]; then
  echo "找不到模拟器：$DEVICE_NAME" >&2
  xcrun simctl list devices available
  exit 1
fi
echo "使用模拟器 $DEVICE_NAME ($UDID)"

# CI 里先单独跑一次 “boot”：放到后台开机，和打包同时进行
if [ "${1:-}" = "boot" ]; then
  nohup xcrun simctl boot "$UDID" >/dev/null 2>&1 &
  exit 0
fi
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
# 关掉第一次弹键盘时的“滑动输入”介绍，不然终端截图的下半截被它盖住
xcrun simctl spawn "$UDID" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true || true
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
xcrun simctl install "$UDID" "$APP"
# 应用把演示页面准备好以后会写这个文件（见 LaunchOptions.signalReady）
MARKER="$(xcrun simctl get_app_container "$UDID" "$BUNDLE_ID" data)/tmp/demo-ready"

DIAG="$OUT/diag"
mkdir -p "$DIAG"

# 截图后确认应用还活着；没活着就把崩溃报告收进诊断目录
check_alive() {
  local name=$1 pid=$2
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo "  ${name}：进程 ${pid} 仍在运行"
  else
    echo "::warning::$name 截图后应用进程 $pid 已退出"
    cp ~/Library/Logs/DiagnosticReports/Komari* "$DIAG/" 2>/dev/null || true
  fi
}

launch() {
  local appearance=$1 screen=$2
  xcrun simctl ui "$UDID" appearance "$appearance"
  sleep 1
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  rm -f "$MARKER"
  # 输出形如 “io.awe0.komari: 12345”
  xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -demo-screen "$screen" | awk '{print $NF}'
}

# 等应用写出标记文件，最多 20 秒；等到了再多等一会儿让动画停稳
wait_ready() {
  local waited=0
  until [ -f "$MARKER" ]; do
    [ $waited -ge 40 ] && return 1
    sleep 0.5
    waited=$((waited + 1))
  done
  sleep 1
}

shoot() {
  local name=$1 appearance=$2 screen=$3 pid attempt
  # 只截一部分：SHOTS 是编号列表（如“35 36 37”），PR 上从描述里的“截图：”一行读
  if [ -n "${SHOTS:-}" ] && ! [[ " $SHOTS " == *" ${name%%-*} "* ]]; then return 0; fi
  for attempt in 1 2 3; do
    pid=$(launch "$appearance" "$screen")
    wait_ready && break
    # 构建机很慢时应用偶尔迟迟画不出第一帧，屏幕上还是启动画面或系统快照
    echo "::warning::${name}：第 ${attempt} 次启动 20 秒内没报告页面就绪"
  done
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png" >/dev/null
  echo "已截图 $name"
  check_alive "$name" "$pid"
}

# 分几个时间点截图，卡住时抓主线程调用栈，再导出这段时间的日志
diagnose() {
  local name=$1 appearance=$2 screen=$3 pid
  pid=$(launch "$appearance" "$screen")
  sleep 1
  xcrun simctl io "$UDID" screenshot "$DIAG/$name-1s.png" >/dev/null
  sleep 2
  xcrun simctl io "$UDID" screenshot "$DIAG/$name-3s.png" >/dev/null
  sleep 5
  xcrun simctl io "$UDID" screenshot "$DIAG/$name-8s.png" >/dev/null
  check_alive "$name" "$pid"
  if kill -0 "$pid" 2>/dev/null; then
    sample "$pid" 3 -file "$DIAG/$name-sample.txt" >/dev/null 2>&1 || true
    ps -o pid,%cpu,rss,command -p "$pid" > "$DIAG/$name-ps.txt" || true
  fi
  xcrun simctl spawn "$UDID" log show --last 30s --style compact \
    --predicate 'process == "Komari"' > "$DIAG/$name-log.txt" 2>&1 || true
  echo "已诊断 $name"
}

# 先空跑一次：首次启动比较慢，系统的欢迎通知也会在这段时间弹完
launch light list >/dev/null
sleep 20

# 截图不对劲时，手动运行工作流并勾选“诊断”
if [ "${DIAGNOSE:-0}" = "1" ]; then
  diagnose detail-charts light detail-charts
  diagnose detail-ping light detail-ping
fi
shoot 1-list-light light list
shoot 2-list-dark dark list
shoot 3-detail-light light detail
shoot 4-detail-charts-light light detail-charts
shoot 5-detail-bottom-light light detail-bottom
shoot 6-detail-charts-dark dark detail-charts
shoot 7-settings-light light settings
shoot 40-settings-dark dark settings
shoot 8-add-light light add
shoot 9-empty-light light empty
shoot 24-pair-light light pair
shoot 26-scan-dark dark scan
shoot 27-widgets-light light widgets
shoot 28-widgets-dark dark widgets
shoot 29-server-style-light light server-style
shoot 25-add-dark dark add
shoot 17-admin-light light admin
shoot 18-admin-dark dark admin
shoot 10-admin-servers-light light admin-servers
shoot 11-admin-server-light light admin-server
shoot 12-admin-server-dark dark admin-server
shoot 16-admin-server-bottom-light light admin-server-bottom
shoot 13-admin-add-light light admin-add
shoot 14-admin-ping-light light admin-ping
shoot 15-admin-ping-task-light light admin-ping-task
shoot 19-admin-exec-light light admin-exec
shoot 20-admin-notify-light light admin-notify
shoot 21-admin-sessions-light light admin-sessions
shoot 22-admin-logs-light light admin-logs
shoot 23-admin-logs-dark dark admin-logs
shoot 30-admin-site-light light admin-site
shoot 31-admin-plugins-light light admin-plugins
shoot 32-admin-data-light light admin-data
shoot 33-admin-traffic-light light admin-traffic
shoot 34-admin-traffic-dark dark admin-traffic
shoot 35-admin-terminal-dark dark admin-terminal
shoot 36-admin-files-light light admin-files
shoot 37-admin-account-light light admin-account
shoot 38-admin-theme-market-light light admin-theme-market
shoot 39-admin-plugin-market-light light admin-plugin-market
shoot 41-admin-plugin-light light admin-plugin
shoot 42-admin-plugin-dark dark admin-plugin
shoot 43-admin-channel-light light admin-channel
