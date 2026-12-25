#!/bin/bash
# @raycast.schemaVersion 1
# @raycast.title 截图
# @raycast.mode silent
# @raycast.description 框选、标注、长截图、提取文字、翻译和置顶
# @raycast.icon 📸

set -euo pipefail
app="$HOME/Applications/TinyCast Capture.app"
if [[ ! -x "$app/Contents/MacOS/TinyCastCapture" ]]; then
    printf '%s\n' "找不到 $app。请先运行本项目的 packaging/install.sh。" >&2
    exit 1
fi
exec /usr/bin/open -g -a "$app" "tinycast-capture://capture"
