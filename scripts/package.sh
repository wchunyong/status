#!/usr/bin/env bash
# 构建「本地可运行的」开发 .app bundle（未正式签名，仅本地测试用）。
# 正式分发需 Developer ID 签名 + notarytool 公证（ROADMAP R-026 / D5）。
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="0.1.2"
BUILD=3
BUNDLE_ID="com.wchunyong.status"
ICON="assets/icon/Status.icns"

echo "▶ swift build -c release"
case "${1:-}" in
  --fan)
    [[ $# == 1 ]] || exit 2
    VERSION="0.1.9"
    BUILD=11
    FLAGS=(-c release -Xswiftc -DFAN_LOCAL_STATUS)
    STATUS_FAN_LAB=1 swift build "${FLAGS[@]}" --scratch-path .build/status-local --product Status
    swift build "${FLAGS[@]}" --package-path Experiments/FanProbe --scratch-path .build/fan-probe-local
    BINARY=".build/status-local/release/Status"
    ;;
  "")
    STATUS_FAN_LAB=0 swift build -c release
    BINARY=".build/release/Status"
    ;;
  *) echo "usage: $0 [--fan]" >&2; exit 2 ;;
esac
OUT_DIR="build"
APP="$OUT_DIR/Status.app"

echo "▶ assemble $APP"
# 仅更新应用，保留 build/ 下的截图等其他产物。
if [[ -e "$APP" ]]; then
  /usr/bin/trash "$APP"
fi
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Status"
chmod +x "$APP/Contents/MacOS/Status"
if [[ -f "$ICON" ]]; then
  cp "$ICON" "$APP/Contents/Resources/Status.icns"
  # 为 SwiftUI 资源查找提供真实的应用资源目录，沿用现有的图标。
  CATALOG=".build/StatusAssets.xcassets"
  ICONSET="$CATALOG/Status.appiconset"
  mkdir -p "$ICONSET"
  cp assets/icon/Status.iconset/*.png "$ICONSET/"
  {
    echo '{"images":['
    comma=""
    for size in 16 32 128 256 512; do
      for scale in 1 2; do
        suffix=""
        if [[ "$scale" == "2" ]]; then suffix="@2x"; fi
        printf '%s{"idiom":"mac","size":"%sx%s","scale":"%sx","filename":"icon_%sx%s%s.png"}' \
          "$comma" "$size" "$size" "$scale" "$size" "$size" "$suffix"
        comma=","
      done
    done
    echo '],"info":{"author":"xcode","version":1}}'
  } > "$ICONSET/Contents.json"
  xcrun actool "$CATALOG" --platform macosx --minimum-deployment-target 14.0 \
    --app-icon Status --output-partial-info-plist .build/StatusAssets.plist \
    --compile "$APP/Contents/Resources"
else
  echo "⚠️ missing icon: $ICON"
fi

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Status</string>
  <key>CFBundleDisplayName</key><string>Status</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleExecutable</key><string>Status</string>
  <key>CFBundleIconFile</key><string>Status</string>
  <key>CFBundleIconName</key><string>Status</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF

# 本机更新尽量沿用同一身份，避免旧登录项仍绑定上次临时签名。
IDENTITY="${STATUS_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  candidates="$(security find-identity -v -p codesigning | awk '/"Apple Development: / {print $2}')"
  if [[ -n "$candidates" && "$candidates" != *$'\n'* ]]; then
    IDENTITY="$candidates"
  else
    IDENTITY="-"
    echo "⚠️ 使用 ad-hoc 签名，更新后可能需要重新添加登录项。可设置 STATUS_SIGN_IDENTITY 指定开发证书。"
  fi
fi
echo "▶ codesign (仅供本机使用)"
# A separate identity keeps activation and login-item ownership unambiguous.
settings="$APP/Contents/Helpers/StatusSettings.app"
mkdir -p "$settings/Contents/MacOS" "$settings/Contents/Resources"
cp "$BINARY" "$settings/Contents/MacOS/StatusSettings"
cp "$APP/Contents/Info.plist" "$settings/Contents/Info.plist"
plutil -replace CFBundleExecutable -string StatusSettings "$settings/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID.settings" "$settings/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string "Status 设置" "$settings/Contents/Info.plist"
plutil -replace CFBundleName -string StatusSettings "$settings/Contents/Info.plist"
if [[ -f "$ICON" ]]; then cp "$ICON" "$settings/Contents/Resources/Status.icns"; fi
codesign --force --options runtime --sign "$IDENTITY" --timestamp=none "$settings"
if [[ "${1:-}" == --fan ]]; then
  [[ "$IDENTITY" != "-" ]] || { echo "温控包需要 Apple 开发者签名" >&2; exit 1; }
  label="$BUNDLE_ID.helper"
  plist="$APP/Contents/Library/LaunchDaemons/$label.plist"
  mkdir -p "$(dirname "$plist")"
  sed "s/com[.]wchunyong[.]status[.]fanlab[.]helper/$label/g" \
    Experiments/FanProbe/com.wchunyong.status.fanlab.helper.plist > "$plist"
  plutil -lint "$plist"
  cp .build/fan-probe-local/release/{FanProbe,FanWatch} "$APP/Contents/MacOS/"
  codesign --force --options runtime --sign "$IDENTITY" --identifier "$BUNDLE_ID.watch" --timestamp=none "$APP/Contents/MacOS/FanWatch"
  codesign --force --options runtime --sign "$IDENTITY" --identifier "$label" --timestamp=none "$APP/Contents/MacOS/FanProbe"
  codesign --force --options runtime --sign "$IDENTITY" --timestamp=none "$APP"
else
  codesign --force --sign "$IDENTITY" --timestamp=none "$APP"
fi
codesign --verify --strict --deep "$APP"

echo "✅ built: $APP"
echo "   请安装到 /Applications 后运行，避免登录项指向构建目录。"
