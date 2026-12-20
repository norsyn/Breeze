#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="${TMPDIR:-/tmp}/Breeze-build"
mkdir -p "$base"
app="$(mktemp -d "$base/build.XXXXXXXX")/Breeze.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/Breeze.iconset
swift scripts/Icon.swift
iconutil -c icns .build/Breeze.iconset -o "$app/Contents/Resources/Breeze.icns"
swift build -c release -Xswiftc -Osize
mkdir -p "$app/Contents/Helpers"
ditto --norsrc "$(swift build -c release --show-bin-path)/BreezeHelper" "$app/Contents/Helpers/BreezeHelper"
strip -x "$app/Contents/Helpers/BreezeHelper"
codesign --force --options runtime --sign - "$app/Contents/Helpers/BreezeHelper"
ditto --norsrc "$(swift build -c release --show-bin-path)/Breeze" "$app/Contents/MacOS/Breeze"
strip -x "$app/Contents/MacOS/Breeze"
ditto --norsrc LICENSE "$app/Contents/Resources/LICENSE"
ditto --norsrc Info.plist "$app/Contents/Info.plist"
ditto --norsrc LICENSE-FanCurve "$app/Contents/Resources/LICENSE-FanCurve"
digest="$(shasum -a 256 "$app/Contents/Helpers/BreezeHelper" | cut -d ' ' -f 1)"
plutil -insert BreezeHelperSHA256 -string "$digest" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --options runtime --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
"$app/Contents/MacOS/Breeze" --verify-bundle
if [[ -e "$base/Breeze.app" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw "$base/Breeze.app/Contents/Info.plist")" == io.github.norsyn.Breeze ]] || exit 1
    mv "$base/Breeze.app" "$(dirname "$app")/previous.app"
fi
if ! mv "$app" "$base/Breeze.app"; then
    if [[ -d "$(dirname "$app")/previous.app" ]]; then
        mv "$(dirname "$app")/previous.app" "$base/Breeze.app"
    fi
    exit 1
fi
rm -rf "$(dirname "$app")/previous.app"
rmdir "$(dirname "$app")"
echo "$base/Breeze.app"
