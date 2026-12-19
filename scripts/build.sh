#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="${TMPDIR:-/tmp}/Breeze-build"
mkdir -p "$base"
app="$(mktemp -d "$base/build.XXXXXXXX")/Breeze.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Breeze.iconset
swift scripts/Icon.swift
iconutil -c icns .build/Breeze.iconset -o "$app/Contents/Resources/Breeze.icns"
swift build -c release
mkdir -p "$app/Contents/Helpers"
ditto --norsrc "$(swift build -c release --show-bin-path)/BreezeHelper" "$app/Contents/Helpers/BreezeHelper"
strip -x "$app/Contents/Helpers/BreezeHelper"
codesign --force --sign - "$app/Contents/Helpers/BreezeHelper"
ditto --norsrc "$(swift build -c release --show-bin-path)/Breeze" "$app/Contents/MacOS/Breeze"
strip -x "$app/Contents/MacOS/Breeze"
ditto --norsrc LICENSE "$app/Contents/Resources/LICENSE"
ditto --norsrc Info.plist "$app/Contents/Info.plist"
ditto --norsrc LICENSE-FanCurve "$app/Contents/Resources/LICENSE-FanCurve"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
if [[ -e "$base/Breeze.app" ]]; then
    mv "$base/Breeze.app" "$(dirname "$app")/previous.app"
fi
mv "$app" "$base/Breeze.app"
echo "$base/Breeze.app"
