#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
app="$PWD/build/StatusFanLab.app"
lab="$PWD/.build/status-fan"
probe="$PWD/.build/fan-probe"
STATUS_FAN_LAB=1 swift build --scratch-path "$lab" -c release --product Status
swift build -c release --package-path Experiments/FanProbe --scratch-path "$probe"
[[ ! -e "$app" ]] || /usr/bin/trash "$app"
mkdir -p "$app/Contents/MacOS"
cp "$lab/release/Status" "$app/Contents/MacOS/Status"
cp "$probe/release/FanProbe" "$app/Contents/MacOS/FanProbe"
identity="${STATUS_SIGN_IDENTITY:--}"
codesign --force --timestamp=none --sign "$identity" "$app/Contents/MacOS/FanProbe"
digest="$(/usr/bin/openssl dgst -sha256 < "$app/Contents/MacOS/FanProbe")"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.wchunyong.status.fanlab</string>
<key>CFBundleExecutable</key><string>Status</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>Status Fan Lab</string>
<key>LSUIElement</key><true/>
<key>FanProbeSHA256</key><string>$digest</string>
</dict></plist>
PLIST
codesign --force --timestamp=none --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
echo "$app"
