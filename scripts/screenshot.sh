#!/bin/bash
# Seed demo data, capture real in-app screenshots (no screen-recording permission required)
# and refresh the website screenshot assets.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

OUT_DIR="${JN_SCREENSHOT_OUT:-$ROOT/website/assets/screenshots}"
CAPTURE_DELAY="${JN_SCREENSHOT_DELAY:-3.4}"
AUTH_PORT="${JN_SCREENSHOT_AUTH_PORT:-18991}"
GW_PORT="${JN_SCREENSHOT_GATEWAY_PORT:-8317}"
BRAND_DIR="$ROOT/branding/exports"
BIN="$ROOT/.build/debug/JN-Router"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/jn-router-shots.XXXXXX")"
SEED_HOME="$TMP_DIR/seed-home"
LOGIN_HOME="$TMP_DIR/login-home"
RAW_DIR="$TMP_DIR/raw"
mkdir -p "$SEED_HOME" "$LOGIN_HOME" "$RAW_DIR" "$OUT_DIR"

AUTH_PID=""
SERVER_LOG="$TMP_DIR/auth-server.log"
SECRETS_FILE="$TMP_DIR/screenshot-secrets.json"

cleanup() {
  if [[ -n "$AUTH_PID" ]] && kill -0 "$AUTH_PID" 2>/dev/null; then
    kill "$AUTH_PID" 2>/dev/null || true
    wait "$AUTH_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "==> 构建 JN-Router 与演示数据种子"
swift build >/dev/null
if ! swiftc -O Sources/JNCore/*.swift scripts/demo_seed/main.swift -o "$TMP_DIR/demo-seed" >"$TMP_DIR/seed-build.log" 2>&1; then
  echo "演示数据种子编译失败：" >&2
  tail -n 40 "$TMP_DIR/seed-build.log" >&2 || true
  exit 1
fi
# Direct swiftc output is unsigned; ad-hoc sign so macOS executes it immediately.
codesign --force --sign - "$TMP_DIR/demo-seed" >/dev/null 2>&1 || true

echo "==> 生成演示配置与请求日志"
JN_ROUTER_HOME="$SEED_HOME" "$TMP_DIR/demo-seed"

echo "==> 准备演示会话（仅截图模式使用的内存密钥仓）"
python3 - "$SECRETS_FILE" <<'PY'
import json
import sys
import time

path = sys.argv[1]
now = int(time.time())
session = {
    "token": "demo-session-token",
    "user": {
        "id": "1",
        "email": "jenico@jnqj.net",
        "displayName": "Jenico",
        "provider": "jnqj",
        "verified": True,
    },
    "issuedAt": now,
    "expiresAt": now + 30 * 86400,
    "lastValidatedAt": now,
    "deviceID": "demo-device-001",
}
secrets = {
    "auth.session": json.dumps(session, ensure_ascii=False),
    "auth.deviceID": "demo-device-001",
    "provider.11111111-1111-4111-8111-111111111111": "sk-ant-demo-screenshot-key",
    "provider.22222222-2222-4222-8222-222222222222": "sk-demo-openai-screenshot-key",
    "provider.33333333-3333-4333-8333-333333333333": "sk-demo-deepseek-screenshot-key",
    "provider.44444444-4444-4444-8444-444444444444": "AIzaDemoScreenshotKey",
    "provider.55555555-5555-4555-8555-555555555555": "sk-or-v1-demo-screenshot-key",
}
with open(path, "w", encoding="utf-8") as handle:
    json.dump(secrets, handle, ensure_ascii=False)
PY

echo "==> 启动本地模拟认证服务"
DEMO_AUTH_PORT="$AUTH_PORT" python3 scripts/demo_auth_server.py >"$SERVER_LOG" 2>&1 &
AUTH_PID=$!
for _ in $(seq 1 50); do
  if curl -fsS --noproxy '*' "http://127.0.0.1:$AUTH_PORT/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
done
if ! curl -fsS --noproxy '*' "http://127.0.0.1:$AUTH_PORT/health" >/dev/null 2>&1; then
  echo "模拟认证服务启动失败：" >&2
  cat "$SERVER_LOG" >&2 || true
  exit 1
fi

run_capture() {
  local name="$1" home="$2" section="$3" delay="$4" secrets_file="$5"
  local out="$RAW_DIR/$name.png"
  local log="$TMP_DIR/$name.log"
  local app_pid
  local args=(
    "JN_ROUTER_HOME=$home"
    "JN_ROUTER_SCREENSHOT=1"
    "JN_ROUTER_CAPTURE_PATH=$out"
    "JN_ROUTER_CAPTURE_DELAY=$delay"
    "JN_ROUTER_AUTH_BASE=http://127.0.0.1:$AUTH_PORT"
    "JN_ROUTER_BRAND_DIR=$BRAND_DIR"
    "JN_ROUTER_PORT=$GW_PORT"
  )
  if [[ -n "$section" ]]; then
    args+=("JN_ROUTER_SCREENSHOT_SECTION=$section")
  fi
  if [[ -n "$secrets_file" ]]; then
    args+=("JN_ROUTER_SCREENSHOT_SECRETS=$secrets_file")
  fi
  env "${args[@]}" "$BIN" >"$log" 2>&1 &
  app_pid=$!
  local waited=0
  while kill -0 "$app_pid" 2>/dev/null; do
    if [[ "$waited" -ge 200 ]]; then
      kill "$app_pid" 2>/dev/null || true
      wait "$app_pid" 2>/dev/null || true
      echo "截屏超时：$name" >&2
      tail -n 20 "$log" >&2 || true
      exit 1
    fi
    sleep 0.1
    waited=$((waited + 1))
  done
  wait "$app_pid" || {
    echo "截屏进程失败：$name" >&2
    tail -n 30 "$log" >&2 || true
    exit 1
  }
  if [[ ! -s "$out" ]]; then
    echo "截屏未生成：$name" >&2
    tail -n 30 "$log" >&2 || true
    exit 1
  fi
  echo "    captured $name"
}

echo "==> 捕获应用界面截图"
for section in overview requests providers routing privacy tokens updates settings; do
  run_capture "$section" "$SEED_HOME" "$section" "$CAPTURE_DELAY" "$SECRETS_FILE"
done

echo "==> 捕获登录页截图"
run_capture "login" "$LOGIN_HOME" "" "2.8" ""

echo "==> 压缩并写入 $OUT_DIR"
for name in overview requests providers routing privacy tokens updates settings login; do
  src="$RAW_DIR/$name.png"
  dst="$OUT_DIR/$name.png"
  sips --resampleWidth 1680 "$src" --out "$dst" >/dev/null
done

echo "==> 截图完成"
for name in overview requests providers routing privacy tokens updates settings login; do
  file="$OUT_DIR/$name.png"
  dims="$(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null | awk '/pixelWidth/{w=$2}/pixelHeight/{h=$2}END{print w "x" h}')"
  size="$(du -h "$file" | awk '{print $1}')"
  echo "    $name.png  $dims  $size"
done
