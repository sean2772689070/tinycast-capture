#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title 截图设置
# @raycast.mode silent
# @raycast.description 设置默认屏幕、完成方式和取色放大镜

set -euo pipefail
app="/Applications/TinyCast Capture.app"
if [[ ! -x "$app/Contents/MacOS/TinyCastCapture" ]]; then
    printf '%s\n' "找不到 $app。请先安装 TinyCast Capture。" >&2
    exit 1
fi
exec /usr/bin/open -a "$app" "tinycast-capture://settings"
