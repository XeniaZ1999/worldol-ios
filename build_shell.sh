#!/usr/bin/env bash
# 编译 iOS 壳（不含 www），产出「未签名」worldol-shell-unsigned.ipa + sha256。
# 运行环境：macOS + Xcode（或 Xcode Command Line Tools）。不需要任何 Apple 账号。
# 用法：bash build_shell.sh
set -euo pipefail

APP_NAME="WorldOL"
APP_DIR="dist/Payload/${APP_NAME}.app"
IPA="worldol-shell-unsigned.ipa"

cd "$(dirname "${BASH_SOURCE[0]}")"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
TARGET="arm64-apple-ios14.0"

echo "[1] SDK      : $SDK"
echo "[1] SDK 版本 : $(xcrun --sdk iphoneos --show-sdk-version)"
echo "[1] swiftc   : $(swiftc --version 2>&1 | sed -n 1p)"

rm -rf dist "$IPA" "$IPA.sha256"
mkdir -p "$APP_DIR"

# swiftc 直编：没有任何签名动作，产物天然 unsigned
echo "[2] 编译 Sources/*.swift -> $APP_DIR/$APP_NAME"
swiftc \
  -sdk "$SDK" \
  -target "$TARGET" \
  -swift-version 5 \
  -O \
  -o "$APP_DIR/$APP_NAME" \
  Sources/main.swift \
  Sources/AppDelegate.swift \
  Sources/GameViewController.swift \
  Sources/LocalHTTPServer.swift \
  Sources/SaveBridge.swift \
  Sources/Keychain.swift

cp Info.plist "$APP_DIR/Info.plist"
printf 'APPL????' > "$APP_DIR/PkgInfo"

# 断言未签名
if [ -e "$APP_DIR/_CodeSignature" ] || [ -e "$APP_DIR/embedded.mobileprovision" ]; then
  echo "[3] 失败：出现签名物，产物不是 unsigned" >&2
  exit 1
fi
if codesign -dv "$APP_DIR" >/dev/null 2>&1; then
  echo "[3] 失败：codesign 认为已签名，产物不是 unsigned" >&2
  exit 1
fi
echo "[3] 未签名校验通过"

# 壳内不放 www：www 由 Windows 端 stage_ipa.py 从 APK 装配进成品 IPA
echo "[4] 打包 $IPA"
( cd dist && zip -rq "../$IPA" Payload )
rm -rf dist

SHA="$(shasum -a 256 "$IPA" | tee "$IPA.sha256")"
SIZE="$(ls -lh "$IPA" | awk '{print $5}')"

echo "[5] 完成"
echo "    产物  : $IPA ($SIZE)"
echo "    摘要  : $SHA"
echo "    校验  : $IPA.sha256"
echo "    下一步: 把 $IPA 交给 stage_ipa.py，与 APK 里的 assets/www 一起装成成品 unsigned IPA"
