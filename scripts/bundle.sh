#!/bin/bash
# Builds build/Misprint.app.
#   TRY=1   a copy to work on, "build/Misprint Try.app", with settings of its own
set -euo pipefail
cd "$(dirname "$0")/.."

[[ $(uname -m) == arm64 ]] || { echo "Misprint is for Apple silicon Macs." >&2; exit 1; }
scripts/swift.sh build -c release --product Misprint
products=$(scripts/swift.sh build -c release --show-bin-path)

app=build/Misprint${TRY:+ Try}.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Support/Info.plist "$app/Contents/Info.plist"
[[ -z ${TRY:-} ]] || plutil -replace CFBundleIdentifier -string io.github.neokumar1.Misprint.debug "$app/Contents/Info.plist"
cp LICENSE THIRD-PARTY.txt "$app/Contents/Resources/"
[[ ! -e Support/Misprint.icns ]] || cp Support/Misprint.icns "$app/Contents/Resources/"
cp "$products/Misprint" "$app/Contents/MacOS/Misprint"
# The entitlements put the app in macOS's sandbox: no internet, and only the files someone picks.
codesign --force --options runtime --timestamp=none --entitlements Support/Misprint.entitlements --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
