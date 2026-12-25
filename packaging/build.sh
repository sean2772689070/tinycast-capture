#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
cargo build --release --locked

app="dist/TinyCast Capture.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
icon_stage="$(mktemp -d "$PWD/dist/.icon.XXXXXX")"
trap 'rm -rf -- "$icon_stage"' EXIT
xcrun swift packaging/AppIcon.swift "$icon_stage/Capture.iconset" "dist/CaptureIcon.png"
/usr/bin/iconutil -c icns "$icon_stage/Capture.iconset" -o "$app/Contents/Resources/Capture.icns"
cp packaging/Info.plist "$app/Contents/Info.plist"
cp ocr/worker.py "$app/Contents/Resources/worker.py"
xcrun swiftc -parse-as-library -O -whole-module-optimization -target "$(uname -m)-apple-macosx26.0" \
    -import-objc-header native/CaptureCore.h native/*.swift \
    -L target/release -ltinycast_capture -o "$app/Contents/MacOS/TinyCastCapture"
translation="$app/Contents/PlugIns/CaptureTranslation.bundle"
mkdir -p "$translation/Contents/MacOS"
cp packaging/Translation-Info.plist "$translation/Contents/Info.plist"
xcrun swiftc -O -emit-library -target "$(uname -m)-apple-macosx26.0" \
    native/translation/TranslationView.swift -o "$translation/Contents/MacOS/CaptureTranslation"
codesign --force --sign - "$translation"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
