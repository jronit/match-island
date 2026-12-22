#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

app="$PWD/dist/Build.noindex/Match Island.app"
macos="$app/Contents/MacOS"
mkdir -p "$macos" "$app/Contents/Resources" .build/modules
target="$(uname -m)-apple-macos14.0"
xcrun swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$target" \
    -module-cache-path "$PWD/.build/modules" -module-name MatchIsland \
    Sources/*.swift -o "$macos/MatchIsland" &
building=$!
xcrun swiftc -O -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$target" \
    -module-cache-path "$PWD/.build/modules" -module-name island \
    Helper/main.swift Sources/JobMessage.swift -o "$macos/island"
wait "$building"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/MatchIsland.icns "$app/Contents/Resources/MatchIsland.icns"
/usr/bin/codesign --force --sign - --options runtime "$macos/island"
/usr/bin/codesign --force --sign - --options runtime \
    --entitlements Resources/MatchIsland.entitlements "$app"
echo "$app"
