#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Another app may have the same name. That one stays.
if [[ -e /Applications/Misprint.app && $(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" /Applications/Misprint.app/Contents/Info.plist 2>/dev/null) != io.github.neokumar1.Misprint ]]; then
    echo "There's a different app called Misprint in your Applications folder. Move or rename it first." >&2
    exit 1
fi
osascript -e 'if application id "io.github.neokumar1.Misprint" is running then tell application id "io.github.neokumar1.Misprint" to quit' >/dev/null 2>&1 || true
# It finishes a file that's being saved first.
for _ in {1..60}; do pgrep -xq Misprint || break; sleep 0.3; done
if pgrep -xq Misprint; then echo "Misprint is still open. Quit it and try again." >&2; exit 1; fi
rm -rf /Applications/Misprint.app
ditto build/Misprint.app /Applications/Misprint.app
# Now and then macOS is still busy with the old one.
open /Applications/Misprint.app 2>/dev/null || { sleep 1; open /Applications/Misprint.app; }
echo "Installed. Misprint is in your Applications folder."
