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
# Assets.car has the icon's dark, clear and tinted looks. See scripts/icon.sh.
cp Support/Assets.car Support/Misprint.icns LICENSE "$app/Contents/Resources/"
cp "$products/Misprint" "$app/Contents/MacOS/Misprint"
codesign --force --options runtime --timestamp=none --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
