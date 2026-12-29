#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

app="$PWD/dist/Build.noindex/Match Island.app"
macos="$app/Contents/MacOS"
mkdir -p "$macos" "$app/Contents/Resources" .build/modules
# Pin a local certificate when configured. Never silently switch an existing
# signed checkout back to ad hoc signing if the identity becomes unavailable.
identity_file=".build/signing-identity"
identity="-"
if [[ -f "$identity_file" ]]; then
    identity="$(cat "$identity_file")"
    if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
        echo "error: Expected a code-signing certificate fingerprint in $identity_file" >&2
        exit 1
    fi
    if ! /usr/bin/security find-identity -p codesigning | grep -Fi "$identity" > /dev/null; then
        echo "error: Match Island signing identity unavailable. Check the login Keychain." >&2
        exit 1
    fi
fi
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
# Local namespace only. The signed bundle gets an ID, never an account or token.
install_id_file=".build/installation-id"
if [ ! -s "$install_id_file" ]; then
    (umask 077; /usr/bin/uuidgen > "$install_id_file")
fi
/usr/bin/plutil -insert MatchIslandInstallation -string "$(cat "$install_id_file")" "$app/Contents/Info.plist"
cp Resources/katex.min.js Resources/KaTeX-LICENSE.txt "$app/Contents/Resources/"
cp Resources/MatchIsland.icns "$app/Contents/Resources/MatchIsland.icns"
/usr/bin/codesign --force --sign "$identity" --timestamp=none --options runtime "$macos/island"
# With a certificate, codesign ties permissions to it. Without one, macOS would tie them to one exact build,
# so naming the app keeps them after a rebuild. Any local program could claim the same name, so use a real
# certificate to share the app.
requirement=()
if [[ "$identity" == "-" ]]; then
    requirement=(--requirements '=designated => identifier "com.matchisland.prototype"')
fi
/usr/bin/codesign --force --sign "$identity" --timestamp=none --options runtime \
    ${requirement[@]+"${requirement[@]}"} --entitlements Resources/MatchIsland.entitlements "$app"
/usr/bin/codesign --verify --strict "$app"
if [[ "$identity" != "-" ]]; then
    /usr/bin/codesign --verify -R="identifier \"com.matchisland.prototype\" and certificate leaf = H\"$identity\"" "$app"
fi
echo "$app"
