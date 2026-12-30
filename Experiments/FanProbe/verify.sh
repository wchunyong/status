#!/bin/bash
# 仅用于本次单风扇 Mac mini M4。默认只读，必须从交互式终端明确选择真机测试。
set -euo pipefail
cd "$(dirname "$0")/../.."
app="/Applications/Macs Fan Control.app"
bundle="com.crystalidea.macsfancontrol"
match="^/Applications/Macs Fan Control[.]app/Contents/MacOS/Macs Fan Control( .*)?$"
mode="${1:---observe}"
[[ $# -le 1 && ( "$mode" == --observe || "$mode" == --sequence ) ]] || exit 2
[[ "$(/usr/sbin/sysctl -n hw.model)" == Mac16,10 && "$EUID" -ne 0 ]] || exit 2
args=(--package-path Experiments/FanProbe --scratch-path "$PWD/.build/fan-probe" -c release)
swift build "${args[@]}"
probe="$(swift build "${args[@]}" --show-bin-path)/FanProbe"
"$probe" 3
[[ "$mode" == --sequence ]] || exit 0
[[ -t 0 && -t 1 && -d "$app" ]] || { echo "请在本机终端前台运行。"; exit 2; }
pid="$(/usr/bin/pgrep -f "$match")"
[[ "$pid" =~ ^[0-9]+$ ]] || exit 2
preset="$(/usr/bin/defaults read "$bundle" ActivePreset)"
[[ "$preset" == Unsaved:* && "$(printf '%s' "${preset#Unsaved:}" | /usr/bin/base64 -D)" == "UNSAVED|2,cpu_core_average,49,90" ]] || {
  echo "原预设已改变，不执行此机专用测试。"
  exit 2
}
evidence="$PWD/build/QA/FanProbe"
mkdir -p "$evidence"
log="$(mktemp "$evidence/trial.XXXXXXXX")"
echo "测试记录：$log"
echo "将临时退出 Macs Fan Control，测试 2000 RPM 和 15 秒限幅温控，然后恢复原预设。"
/usr/bin/sudo -v
restore() {
  trap - EXIT
  trap '' INT TERM HUP
  if ! /usr/bin/pgrep -f "$match" >/dev/null; then
    /usr/bin/open -gj "$app" --args /minimized
  fi
  sleep 4
  /usr/bin/pgrep -f "$match" >/dev/null && [[ "$(/usr/bin/defaults read "$bundle" ActivePreset)" == "$preset" ]] || {
    echo "未确认原预设，请检查 Macs Fan Control。" >&2
    exit 1
  }
  echo "Restored original preset" | /usr/bin/tee -a "$log"
  "$probe" 4 | /usr/bin/tee -a "$log" | /usr/bin/awk -F, '{print} END {exit !($2 == 1 && $3 > 0 && $4 > 0)}'
}
trap restore EXIT
trap 'exit 1' HUP TERM INT
/usr/bin/swift -e "import AppKit; guard let app = NSRunningApplication(processIdentifier: $pid), app.bundleIdentifier == \"$bundle\", app.terminate() else { exit(1) }"
sleep 5
if /usr/bin/pgrep -f "$match" >/dev/null; then exit 1; fi
[[ "$(/usr/bin/defaults read "$bundle" ActivePreset)" == "$preset" ]]
"$probe" 2 | /usr/bin/tee -a "$log"
/usr/bin/sudo -n "$probe" --sequence | /usr/bin/tee -a "$log"
