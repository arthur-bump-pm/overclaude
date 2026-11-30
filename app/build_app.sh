#!/bin/bash
# Builds build/overclaude.app (release, ad-hoc signed) for this Mac.
#   --install   also copies it to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"
APP="overclaude"
BUNDLE="build/$APP.app"
swift build -c release
PRODUCTS=".build/release"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$PRODUCTS/OverclaudeBar" "$BUNDLE/Contents/MacOS/OverclaudeBar"
cp Sources/OverclaudeBar/Info.plist "$BUNDLE/Contents/Info.plist"
# The character art, read from Contents/Resources/Art (not from the build folder).
cp -R Sources/OverclaudeBar/Resources/Art "$BUNDLE/Contents/Resources/Art"
codesign --force --sign - "$BUNDLE"
echo "Built $BUNDLE"
if [[ " $* " == *" --install "* ]]; then
    osascript -e "quit app \"$APP\"" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x OverclaudeBar >/dev/null || break; sleep 0.3; done
    rm -rf "/Applications/$APP.app"
    ditto "$BUNDLE" "/Applications/$APP.app"
    for _ in 1 2 3; do open "/Applications/$APP.app" 2>/dev/null && break; sleep 1; done
    echo "Installed and launched /Applications/$APP.app"
fi
