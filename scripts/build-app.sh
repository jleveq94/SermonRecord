#!/bin/bash
# Builds build/SermonRecord.app for both Apple Silicon and Intel. Needs Xcode 15.3 or later.
# RELEASE_TAG (such as v1.2.0) sets the app's version. Without it, the version is 0.0.0, a development build.
# Set SIGN_IDENTITY to a "Developer ID Application" certificate to sign it for other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(scripts/version.sh "${RELEASE_TAG:-}")
app=build/SermonRecord.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

binaries=()
for arch in arm64 x86_64; do
  options=(-c release --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch")
  swift build "${options[@]}" --product SermonRecord
  binaries+=("$(swift build "${options[@]}" --show-bin-path)/SermonRecord")
done
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/SermonRecord"

cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "${BUILD_NUMBER:-1}" "$app/Contents/Info.plist"
cp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp -R Resources/Fonts "$app/Contents/Resources/"
xcrun actool Resources/Assets.xcassets --compile "$app/Contents/Resources" --platform macosx --minimum-deployment-target 14.0 \
  --accent-color AccentColor --output-partial-info-plist "$(mktemp -d)/assets.plist" >/dev/null
[[ -f "$app/Contents/Resources/Assets.car" ]] || { echo "error: the accent color is missing"; exit 1; }
iconset=$(mktemp -d)/AppIcon.iconset
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  # NDI and Blackmagic load libraries signed by other companies.
  codesign --force --options runtime --timestamp --entitlements Resources/SermonRecord.entitlements --sign "$SIGN_IDENTITY" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"
lipo -info "$app/Contents/MacOS/SermonRecord"
echo "Built $app, version $version"
