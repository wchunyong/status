#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
identifier=com.wchunyong.status.fanlab
product=StatusFanLab
suffix=""
name="Status Fan Lab"
if [[ $# == 1 && "$1" == --qualification ]]; then
    identifier+=.trial6
    product=StatusFanTrial
    suffix=-trial
    name="Status Fan Trial"
    set -- -Xswiftc -DFAN_QUALIFICATION
elif [[ $# != 0 ]]; then
    echo "usage: $0 [--qualification]" >&2
    exit 2
fi
app="$PWD/build/$product.app"
lab="$PWD/.build/status-fan$suffix"
probe="$PWD/.build/fan-probe$suffix"
identity="${STATUS_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development:/ && !found {print $2; found=1}')}"
[[ -n "$identity" && "$identity" != "-" ]] || { echo "需要 Apple 开发者签名" >&2; exit 1; }
label="$identifier.helper"
STATUS_FAN_LAB=1 swift build "$@" --scratch-path "$lab" -c release --product Status
swift build "$@" -c release --package-path Experiments/FanProbe --scratch-path "$probe"
[[ ! -e "$app" ]] || /usr/bin/trash "$app"
mkdir -p "$app/Contents/MacOS"
cp "$lab/release/Status" "$app/Contents/MacOS/Status"
cp "$probe/release/FanProbe" "$app/Contents/MacOS/FanProbe"
cp "$probe/release/FanWatch" "$app/Contents/MacOS/FanWatch"
codesign --force --options runtime --timestamp=none --sign "$identity" --identifier "$identifier.watch" "$app/Contents/MacOS/FanWatch"
mkdir -p "$app/Contents/Library/LaunchDaemons"
sed "s/com[.]wchunyong[.]status[.]fanlab[.]helper/$label/g" \
    Experiments/FanProbe/com.wchunyong.status.fanlab.helper.plist > "$app/Contents/Library/LaunchDaemons/$label.plist"
plutil -lint "$app/Contents/Library/LaunchDaemons/$label.plist"
codesign --force --options runtime --timestamp=none --sign "$identity" --identifier "$label" "$app/Contents/MacOS/FanProbe"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$identifier</string>
<key>CFBundleExecutable</key><string>Status</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>$name</string>
<key>LSUIElement</key><true/>
<key>CFBundleVersion</key><string>6</string>
</dict></plist>
PLIST
codesign --force --options runtime --timestamp=none --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
echo "$app"
