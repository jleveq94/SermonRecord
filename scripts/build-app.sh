#!/bin/bash
# Builds build/SermonRecord.app for both Apple Silicon and Intel. Needs Xcode 15.3 or later.
# Set SIGN_IDENTITY to a "Developer ID Application" certificate to sign it for other Macs.
set -euo pipefail
cd "$(dirname "$0")/.."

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
cp THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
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
echo "Built $app"
