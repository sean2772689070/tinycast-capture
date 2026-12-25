#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
source_app="$PWD/dist/TinyCast Capture.app"
target_app="$HOME/Applications/TinyCast Capture.app"
command_dir="$HOME/Library/Application Support/TinyCast Capture/Commands"

if [[ ! -x "$source_app/Contents/MacOS/TinyCastCapture" ]]; then
    ./packaging/build.sh
fi

codesign --verify --strict "$source_app"
mkdir -p "$HOME/Applications" "$command_dir"
if [[ -e "$target_app" ]]; then
    bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target_app/Contents/Info.plist")
    if [[ "$bundle_id" != local.sean.tinycast.capture ]]; then
        printf '%s\n' "目标位置有其他应用，安装中止。$target_app" >&2
        exit 1
    fi
fi
/usr/bin/ditto "$source_app" "$target_app"
cp packaging/Commands/capture.sh "$command_dir/capture.sh"
chmod +x "$command_dir/capture.sh"
printf '%s\n' "$target_app" "$command_dir"
