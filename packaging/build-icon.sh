#!/bin/bash
set -euo pipefail

stage="$1"
resources="$2"
preview="$3"
catalog="$stage/Assets.xcassets"
app_icon="$catalog/Capture.appiconset"
mkdir -p "$app_icon"

xcrun swift packaging/AppIcon.swift "$stage/Capture.iconset" "$preview"
cp "$stage/Capture.iconset/"*.png "$app_icon/"
cat > "$app_icon/Contents.json" <<'JSON'
{
  "images": [
    {"filename":"icon_16x16.png","idiom":"mac","scale":"1x","size":"16x16"},
    {"filename":"icon_16x16@2x.png","idiom":"mac","scale":"2x","size":"16x16"},
    {"filename":"icon_32x32.png","idiom":"mac","scale":"1x","size":"32x32"},
    {"filename":"icon_32x32@2x.png","idiom":"mac","scale":"2x","size":"32x32"},
    {"filename":"icon_128x128.png","idiom":"mac","scale":"1x","size":"128x128"},
    {"filename":"icon_128x128@2x.png","idiom":"mac","scale":"2x","size":"128x128"},
    {"filename":"icon_256x256.png","idiom":"mac","scale":"1x","size":"256x256"},
    {"filename":"icon_256x256@2x.png","idiom":"mac","scale":"2x","size":"256x256"},
    {"filename":"icon_512x512.png","idiom":"mac","scale":"1x","size":"512x512"},
    {"filename":"icon_512x512@2x.png","idiom":"mac","scale":"2x","size":"512x512"}
  ],
  "info": {"author":"xcode","version":1}
}
JSON

xcrun actool "$catalog" --compile "$resources" --platform macosx --target-device mac \
    --minimum-deployment-target "${MACOSX_DEPLOYMENT_TARGET:-26.0}" --app-icon Capture \
    --output-partial-info-plist "$stage/AppIcon.plist"
test -s "$resources/Assets.car"
test -s "$resources/Capture.icns"
