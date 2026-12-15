#!/bin/bash
# 在一个全新的 Komari 上装好“Komari App 扫码绑定”插件，把绑定流程完整走一遍，再给绑定页面截图。CI 用。
#
# 用法：scripts/plugin_e2e.sh <komari 可执行文件> <插件 zip> <截图目录>
set -euo pipefail

KOMARI=$(realpath "$1")
ZIP=$(realpath "$2")
SHOTS=$(realpath -m "$3")
REPO=$(cd "$(dirname "$0")/.." && pwd)
BASE="http://127.0.0.1:25774"
USER="admin"
PASS="CiPass-2026-komari"
WORK=$(mktemp -d)
JAR="$WORK/cookies"
mkdir -p "$SHOTS"

fail() { echo "::error::$*"; echo "----- Komari 日志 -----"; tail -n 80 "$WORK/komari.log" || true; exit 1; }
step() { echo; echo "== $*"; }

# 检查 JSON 里的一个字段：expect <json> <jq 表达式> <期望值>
expect() {
  local actual
  actual=$(echo "$1" | jq -r "$2")
  [ "$actual" = "$3" ] || fail "$2 应该是 “$3”，实际是 “$actual”：$1"
}

rpc() { # rpc <方法> <参数 JSON> [额外 curl 参数...]
  local method=$1 params=$2; shift 2
  curl -sS -X POST "$BASE/api/rpc2" -H 'Content-Type: application/json' \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$method\",\"params\":$params}" "$@"
}

step "启动 Komari"
cd "$WORK"
KOMARI_LISTEN=127.0.0.1:25774 "$KOMARI" server > "$WORK/komari.log" 2>&1 &
KOMARI_PID=$!
trap 'kill $KOMARI_PID 2>/dev/null || true' EXIT
for _ in $(seq 1 60); do curl -sf "$BASE/api/install/status" >/dev/null 2>&1 && break; sleep 1; done
curl -sf "$BASE/api/install/status" >/dev/null || fail "Komari 没有启动"

step "初始化面板"
curl -sS -X POST "$BASE/api/install/complete" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$USER\",\"password\":\"$PASS\",\"sitename\":\"CI 面板\",\"metric_dsn\":\"$WORK/metrics.db\"}"
echo
for _ in $(seq 1 60); do
  curl -sf "$BASE/api/version" >/dev/null 2>&1 && break
  sleep 1
done
curl -sf "$BASE/api/version" || fail "面板初始化后没有起来"
echo

step "管理员登录"
login=$(curl -sS -c "$JAR" -X POST "$BASE/api/login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$USER\",\"password\":\"$PASS\"}")
expect "$login" .status success

step "上传并启用插件"
size=$(stat -c %s "$ZIP")
init=$(curl -sS -b "$JAR" -X POST "$BASE/api/admin/upload/init" -H 'Content-Type: application/json' \
  -d "{\"purpose\":\"plugin\",\"size\":$size,\"filename\":\"komari-app.zip\"}")
upload_id=$(echo "$init" | jq -r .data.upload_id)
[ -n "$upload_id" ] && [ "$upload_id" != null ] || fail "上传初始化失败：$init"
chunk=$(curl -sS -b "$JAR" -X POST "$BASE/api/admin/upload/chunk" \
  -F "upload_id=$upload_id" -F chunk_index=0 -F "chunk_data=@$ZIP")
expect "$chunk" .status success
merge=$(curl -sS -b "$JAR" -X POST "$BASE/api/admin/upload/merge" -H 'Content-Type: application/json' \
  -d "{\"upload_id\":\"$upload_id\"}")
expect "$merge" .status success
enabled=$(rpc admin:setPluginEnabled '{"short":"komari-app","enabled":true,"approved":true}' -b "$JAR")
echo "$enabled"
[ "$(echo "$enabled" | jq -r '.error // empty')" = "" ] || fail "启用插件失败：$enabled"
sleep 1
plugins=$(rpc admin:listPlugins '{}' -b "$JAR")
expect "$plugins" '.result[] | select(.short=="komari-app") | .running' true

step "公开接口"
info=$(curl -sS "$BASE/api/komari-app/info")
expect "$info" .ok true

step "没登录不能生成绑定码"
status=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/api/komari-app/pair")
[ "$status" = 401 ] || fail "没登录生成绑定码应该是 401，实际 $status"

step "生成绑定码"
pair=$(curl -sS -b "$JAR" -X POST "$BASE/api/komari-app/pair")
expect "$pair" .ok true
expect "$pair" .sitename "CI 面板"
code=$(echo "$pair" | jq -r .code)
[ ${#code} -ge 30 ] || fail "绑定码太短：$code"
id=$(echo "$pair" | jq -r .id)
[ ${#id} -ge 20 ] || fail "轮询 ID 太短：$id"
expect "$(curl -sS -b "$JAR" "$BASE/api/komari-app/pair?id=$id")" .status pending
# 轮询只认 ID：拿绑定码当 ID 查不到
expect "$(curl -sS -b "$JAR" "$BASE/api/komari-app/pair?id=$code")" .status expired

step "换一个：旧码作废"
old=$(curl -sS -b "$JAR" -X POST "$BASE/api/komari-app/pair")
old_code=$(echo "$old" | jq -r .code)
old_id=$(echo "$old" | jq -r .id)
new=$(curl -sS -b "$JAR" -X POST "$BASE/api/komari-app/pair" -d "{\"replace\":\"$old_id\"}")
expect "$new" .ok true
expect "$(curl -sS -b "$JAR" "$BASE/api/komari-app/pair?id=$old_id")" .status expired
expect "$(curl -sS -X POST "$BASE/api/komari-app/claim" -d "{\"code\":\"$old_code\",\"device\":\"x\"}")" .code invalid_code
new_id=$(echo "$new" | jq -r .id)
expect "$(curl -sS -b "$JAR" -X POST "$BASE/api/komari-app/pair/cancel" -d "{\"id\":\"$new_id\"}")" .ok true
expect "$(curl -sS -b "$JAR" "$BASE/api/komari-app/pair?id=$new_id")" .status expired

step "错误的绑定码"
wrong=$(curl -sS -X POST "$BASE/api/komari-app/claim" -d '{"code":"nope","device":"x"}')
expect "$wrong" .code invalid_code

step "领取"
claim=$(curl -sS -X POST "$BASE/api/komari-app/claim" -H 'User-Agent: Komari/1 CFNetwork/3860 Darwin/25.1.0' \
  -d "{\"code\":\"$code\",\"device\":\"CI iPhone\"}")
expect "$claim" .ok true
expect "$claim" .sitename "CI 面板"
token=$(echo "$claim" | jq -r .session_token)
[ ${#token} -eq 64 ] || fail "会话令牌长度不对"

step "用领到的会话访问管理接口"
me=$(rpc common:getMe '{}' -H "Cookie: session_token=$token")
expect "$me" .result.logged_in true
clients=$(rpc admin:listClients '{}' -H "Cookie: session_token=$token")
[ "$(echo "$clients" | jq -r '.error // empty')" = "" ] || fail "绑定后调管理接口失败：$clients"

step "同一个码不能再用"
again=$(curl -sS -X POST "$BASE/api/komari-app/claim" -d "{\"code\":\"$code\",\"device\":\"另一台\"}")
expect "$again" .code already_claimed
status_after=$(curl -sS -b "$JAR" "$BASE/api/komari-app/pair?id=$id")
expect "$status_after" .status claimed
expect "$status_after" .device "CI iPhone"

step "设备列表不带令牌"
devices=$(curl -sS -b "$JAR" "$BASE/api/komari-app/devices")
expect "$devices" '.devices | length' 1
expect "$devices" '.devices[0].name' "CI iPhone"
echo "$devices" | grep -q "$token" && fail "设备列表里出现了会话令牌"
device_id=$(echo "$devices" | jq -r '.devices[0].id')

step "解绑后会话失效"
revoke=$(curl -sS -b "$JAR" -X POST "$BASE/api/komari-app/devices/revoke" -d "{\"id\":\"$device_id\"}")
expect "$revoke" .ok true
me=$(rpc common:getMe '{}' -H "Cookie: session_token=$token")
expect "$me" .result.logged_in false
expect "$(curl -sS -b "$JAR" "$BASE/api/komari-app/devices")" '.devices | length' 0

step "截图用：再绑两台"
for name in "iPhone 17 Pro" "iPad Air"; do
  c=$(curl -sS -b "$JAR" -X POST "$BASE/api/komari-app/pair" | jq -r .code)
  curl -sS -X POST "$BASE/api/komari-app/claim" -d "{\"code\":\"$c\",\"device\":\"$name\"}" | jq -e .ok >/dev/null
done

step "绑定页面截图"
session=$(awk '$6=="session_token"{print $7}' "$JAR")
mkdir -p "$REPO/build"
cat > "$REPO/build/plugin-shot.mjs" <<'EOF'
import { chromium } from "playwright";
const [base, session, out] = process.argv.slice(2);
const browser = await chromium.launch();
for (const scheme of ["light", "dark"]) {
  for (const [name, width] of [["wide", 1100], ["narrow", 420]]) {
    const context = await browser.newContext({ viewport: { width, height: 900 }, deviceScaleFactor: 2, colorScheme: scheme });
    await context.addCookies([{ name: "session_token", value: session, url: base }]);
    const page = await context.newPage();
    const errors = [];
    page.on("pageerror", (e) => errors.push(e.message));
    await page.goto(base + "/api/admin/plugin/komari-app/pages/pair.html");
    await page.waitForSelector("#qr circle", { timeout: 15000 });
    await page.waitForSelector("#devices .row", { timeout: 15000 });
    await page.waitForTimeout(600);
    await page.screenshot({ path: `${out}/pair-${name}-${scheme}.png`, fullPage: true });
    if (errors.length) { console.error(errors); process.exit(1); }
    await context.close();
  }
}
await browser.close();
EOF
node "$REPO/build/plugin-shot.mjs" "$BASE" "$session" "$SHOTS"
ls "$SHOTS"

echo
echo "插件端到端测试通过"
