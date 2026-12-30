#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
app="$PWD/build/StatusFanLab.app"
lab="$PWD/.build/status-fan"
probe="$PWD/.build/fan-probe"
identity="${STATUS_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development:/ && !found {print $2; found=1}')}"
[[ -n "$identity" && "$identity" != "-" ]] || { echo "需要 Apple 开发者签名" >&2; exit 1; }
label=com.wchunyong.status.fanlab.helper
STATUS_FAN_LAB=1 swift build --scratch-path "$lab" -c release --product Status
swift build -c release --package-path Experiments/FanProbe --scratch-path "$probe"
[[ ! -e "$app" ]] || /usr/bin/trash "$app"
mkdir -p "$app/Contents/MacOS"
cp "$lab/release/Status" "$app/Contents/MacOS/Status"
cp "$probe/release/FanProbe" "$app/Contents/MacOS/FanProbe"
cp "$probe/release/FanWatch" "$app/Contents/MacOS/FanWatch"
codesign --force --options runtime --timestamp=none --sign "$identity" --identifier com.wchunyong.status.fanlab.watch "$app/Contents/MacOS/FanWatch"
mkdir -p "$app/Contents/Library/LaunchDaemons"
cp "Experiments/FanProbe/$label.plist" "$app/Contents/Library/LaunchDaemons/"
codesign --force --options runtime --timestamp=none --sign "$identity" --identifier "$label" "$app/Contents/MacOS/FanProbe"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.wchunyong.status.fanlab</string>
<key>CFBundleExecutable</key><string>Status</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>Status Fan Lab</string>
<key>LSUIElement</key><true/>
<key>CFBundleVersion</key><string>5</string>
</dict></plist>
PLIST
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
echo "$app"
