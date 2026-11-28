#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

bundle_version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
version="${1:-$bundle_version}"
version="${version#v}"
if [[ $# -gt 1 || ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || "$version" != "$bundle_version" ]]; then
  printf 'Usage: %s [v%s] — version must match Resources/Info.plist\n' "$0" "$bundle_version" >&2
  exit 1
fi

release_root="$(pwd)/build/release"
output="$release_root/v$version"
mkdir -p "$output"
staging=$(mktemp -d "$release_root/package.XXXXXX")
trap 'rm -rf "$staging"' EXIT

xcodebuild -project Recodile.xcodeproj -scheme Recodile \
  -configuration Release -destination 'generic/platform=macOS' \
  -derivedDataPath "$release_root/DerivedData" \
  ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build

app="$staging/Recodile.app"
ditto "$release_root/DerivedData/Build/Products/Release/Recodile.app" "$app"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"

# The public builds are ad-hoc signed until Developer ID signing and
# notarization are configured. Never apply the development build's custom
# designated requirement to a distribution build.
codesign --force --sign - --options runtime \
  --entitlements Resources/Recodile.entitlements "$app"
verify_app() {
  codesign --verify --deep --strict --verbose=2 "$1"
  local architectures
  architectures=" $(lipo -archs "$1/Contents/MacOS/Recodile") "
  [[ "$architectures" == *' arm64 '* && "$architectures" == *' x86_64 '* ]]
}
verify_app "$app"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$version"
test "$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$app/Contents/Info.plist")" = '15.0'

archive='Recodile-macOS-universal.zip'
disk_image='Recodile-macOS-universal.dmg'
ditto -c -k --sequesterRsrc --keepParent "$app" "$output/$archive"

ln -s /Applications "$staging/Applications"
cp LICENSE "$staging/LICENSE.txt"
cat > "$staging/Install.txt" <<'EOF'
Recodile — macOS 15 or later, Apple silicon and Intel

Drag Recodile.app to Applications, then open it from Applications.

This build is ad-hoc signed and is not notarized by Apple. macOS may block
the first launch. After attempting to open the app, go to System Settings
> Privacy & Security > Open Anyway, and confirm Recodile.
Apple's instructions: https://support.apple.com/en-us/102445

Allow Screen & System Audio Recording when requested. Microphone and
camera permissions are only needed when using those inputs.

Source and releases: https://github.com/ZECTBynmo/Recodile
EOF
hdiutil create -volname "Recodile $version" -srcfolder "$staging" \
  -format UDZO -fs HFS+ -ov "$output/$disk_image"
hdiutil verify "$output/$disk_image"

# Check the actual ZIP payload before publishing it.
verification=$(mktemp -d "$release_root/verify.XXXXXX")
trap 'rm -rf "$staging" "$verification"' EXIT
ditto -x -k "$output/$archive" "$verification"
verify_app "$verification/Recodile.app"

(cd "$output" && shasum -a 256 "$disk_image" "$archive" > SHA256SUMS.txt)
printf '\nRelease assets: %s\n' "$output"
