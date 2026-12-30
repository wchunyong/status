#!/bin/bash
# 离线验证，绝不注册服务、退出其他工具或写入风扇。
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ $# == 0 ]] || exit 2
plutil -lint Experiments/FanProbe/com.wchunyong.status.fanlab.helper.plist
swift test -c release --package-path Experiments/FanProbe --scratch-path .build/fan-probe
STATUS_FAN_LAB=1 swift test --scratch-path .build/status-fan
