#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
cargo build --release --locked --workspace

app="dist/TinyCast Capture.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "dist/Tinycast Capture Commands"
icon_stage="$(mktemp -d "$PWD/dist/.icon.XXXXXX")"
trap 'rm -rf -- "$icon_stage"' EXIT
./packaging/build-icon.sh "$icon_stage" "$app/Contents/Resources" "dist/CaptureIcon.png"
cp packaging/Info.plist "$app/Contents/Info.plist"
cp ocr/worker.py "$app/Contents/Resources/worker.py"
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library -O -whole-module-optimization -target "$(uname -m)-apple-macosx26.0" \
    -import-objc-header native/CaptureCore.h native/*.swift \
    -L target/release -ltinycast_capture -o "$app/Contents/MacOS/TinyCastCapture"
translation="$app/Contents/PlugIns/CaptureTranslation.bundle"
mkdir -p "$translation/Contents/MacOS"
cp packaging/Translation-Info.plist "$translation/Contents/Info.plist"
xcrun swiftc -swift-version 6 -warnings-as-errors -O -emit-library -target "$(uname -m)-apple-macosx26.0" \
    native/translation/TranslationView.swift -o "$translation/Contents/MacOS/CaptureTranslation"
signing_identity="${CAPTURE_SIGNING_IDENTITY:--}"
codesign --force --sign "$signing_identity" "$translation"
codesign --force --sign "$signing_identity" "$app"
codesign --verify --strict "$app"

command_stage="$icon_stage/Tinycast Capture Commands"
mkdir -p "$command_stage"
install -m 755 packaging/Commands/*.sh "$command_stage/"
mv -f "$command_stage/"*.sh "dist/Tinycast Capture Commands/"
