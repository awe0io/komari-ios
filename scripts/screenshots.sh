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
exact, fallback = None, None
for runtime, items in devices.items():
    m = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not m:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in items:
        if d["name"] == name and (exact is None or version > exact[0]):
            exact = (version, d["udid"])
        # 没有指定机型时，退而求其次用最新系统上的 iPhone Pro
        pro = re.fullmatch(r"iPhone (\d+) Pro", d["name"])
        if pro:
            key = (version, int(pro.group(1)))
            if fallback is None or key > fallback[0]:
                fallback = (key, d["udid"])
best = exact or fallback
print(best[1] if best else "")
' "$DEVICE_NAME")

if [ -z "$UDID" ]; then
  echo "找不到模拟器：$DEVICE_NAME" >&2
  xcrun simctl list devices available
  exit 1
fi
echo "使用模拟器 $DEVICE_NAME ($UDID)"

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || true
xcrun simctl install "$UDID" "$APP"

shoot() {
  local name=$1 appearance=$2 screen=$3
  xcrun simctl ui "$UDID" appearance "$appearance"
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE_ID" -demo -demo-screen "$screen"
  sleep 5
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png"
  echo "已截图 $name"
}

shoot 1-list-light light list
shoot 2-list-dark dark list
shoot 3-detail-light light detail
shoot 4-detail-charts-light light detail-charts
shoot 5-detail-bottom-light light detail-bottom
shoot 6-detail-charts-dark dark detail-charts
shoot 7-settings-light light settings
shoot 8-add-light light add
shoot 9-empty-light light empty
