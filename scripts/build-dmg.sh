#!/bin/bash
# Packs build/SermonRecord.app into build/SermonRecord.dmg, then opens the image and checks the app inside.
# Needs dmgbuild: pip install dmgbuild
set -euo pipefail
cd "$(dirname "$0")/.."
dmg=build/SermonRecord.dmg

for attempt in 1 2 3; do # macOS sometimes reports a new image as busy
  rm -f "$dmg"
  dmgbuild -s Resources/dmg-settings.py SermonRecord "$dmg" && break
  [[ $attempt == 3 ]] && { echo "error: the disk image couldn't be created"; exit 1; }
  sleep 5
done
if [[ -n "${SIGN_IDENTITY:-}" ]]; then codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg"; fi

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$dmg"
trap 'hdiutil detach -quiet "$mount" || hdiutil detach -quiet -force "$mount"' EXIT
plist=Contents/Info.plist
codesign --verify --strict "$mount/SermonRecord.app"
[[ "$(readlink "$mount/Applications")" == /Applications ]] || { echo "error: no Applications link in the disk image"; exit 1; }
[[ -f "$mount/.DS_Store" ]] || { echo "error: the disk image has no window layout"; exit 1; }
version=$(plutil -extract CFBundleShortVersionString raw "$mount/SermonRecord.app/$plist")
[[ "$version" == "$(scripts/version.sh "${RELEASE_TAG:-}")" ]] || { echo "error: the app in the disk image has version $version"; exit 1; }
echo "Disk image OK: version $version, build $(plutil -extract CFBundleVersion raw "$mount/SermonRecord.app/$plist"), $(lipo -archs "$mount/SermonRecord.app/Contents/MacOS/SermonRecord"), $(du -h "$dmg" | cut -f1 | tr -d ' ')"
