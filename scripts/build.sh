#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
configuration="${CONFIGURATION:-debug}"
xcrun swift build -c "$configuration" --product Recodile
binary_dir="$(xcrun swift build -c "$configuration" --show-bin-path)"
app="$(pwd)/build/Recodile.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_dir/Recodile" "$app/Contents/MacOS/.Recodile-new"
mv -f "$app/Contents/MacOS/.Recodile-new" "$app/Contents/MacOS/Recodile"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp Resources/BiteWindow.png "$app/Contents/Resources/"
cp Resources/BiteWindowBody.png Resources/BiteWindowEye.png "$app/Contents/Resources/"
# A stable designated requirement helps macOS recognize the same development app
# between local builds. Use a Developer ID identity for distribution.
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --entitlements Resources/Recodile.entitlements \
  --identifier app.recodile.mac -r='designated => identifier "app.recodile.mac"' "$app"
printf 'Built %s\n' "$app"
if [ "${1:-}" = "--run" ]; then open "$app"; fi
