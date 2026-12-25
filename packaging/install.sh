#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
source_app="$PWD/dist/TinyCast Capture.app"
target_app="/Applications/TinyCast Capture.app"
legacy_app="$HOME/Applications/TinyCast Capture.app"
command_dir="$HOME/Library/Application Support/TinyCast Capture/Commands"
bundle_id="local.sean.tinycast.capture"
register="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

if [[ ! -x "$source_app/Contents/MacOS/TinyCastCapture" ]]; then
    ./packaging/build.sh
fi
codesign --verify --deep --strict "$source_app"

for path in "$target_app" "$legacy_app"; do
    if [[ -e "$path" || -L "$path" ]]; then
        id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$path/Contents/Info.plist")
        [[ "$id" == "$bundle_id" && ! -L "$path" ]] || {
            printf '%s\n' "安装位置已有其他应用：$path" >&2
            exit 1
        }
    fi
done

if pgrep -x TinyCastCapture >/dev/null; then
    printf '%s\n' "请关闭截图编辑和置顶窗口后再次安装。" >&2
    exit 1
fi

stage="$(mktemp -d /Applications/.tinycast-capture.XXXXXX)"
restore() {
    if [[ ! -e "$target_app" && -e "$stage/previous" ]]; then
        mv -- "$stage/previous" "$target_app"
    fi
    rm -rf -- "$stage"
}
trap restore EXIT

/usr/bin/ditto "$source_app" "$stage/current"
codesign --verify --deep --strict "$stage/current"
if [[ -d "$target_app" ]]; then mv -- "$target_app" "$stage/previous"; fi
mv -- "$stage/current" "$target_app"
if [[ -d "$legacy_app" ]]; then
    "$register" -u "$legacy_app"
    mkdir -p "$HOME/Library/Application Support/TinyCast Capture"
    backup="$(mktemp -d "$HOME/Library/Application Support/TinyCast Capture/migration.XXXXXX")"
    mv -- "$legacy_app" "$backup/previous-app"
fi
"$register" -u "$source_app" || true
"$register" -f "$target_app"

mkdir -p "$command_dir"
install -m 755 packaging/Commands/*.sh "$command_dir/"
printf '%s\n' "$target_app" "$command_dir"
