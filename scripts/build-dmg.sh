#!/bin/bash
# Packs build/SermonRecord.app, the helper that allows it to open, and the Companion module into build/SermonRecord.dmg, then opens the image and checks the app inside.
# Needs dmgbuild (pip install dmgbuild), and Node.js if the Companion module hasn't been packaged yet.
set -euo pipefail
cd "$(dirname "$0")/.."
dmg=build/SermonRecord.dmg

compgen -G "companion-module/SermonRecord-Companion-Module-*.tgz" >/dev/null || (cd companion-module && npm ci && npm run package)
extras="build/Bitfocus Companion"
rm -rf "$extras"
mkdir -p "$extras"
cp companion-module/SermonRecord-Companion-Module-*.tgz "$extras/"
cp companion-module/README.txt "$extras/SermonRecord-Companion-Module-README.txt"

for attempt in 1 2 3; do # macOS sometimes reports a new image as busy
  rm -f "$dmg"
  dmgbuild -s installer/dmg-settings.py SermonRecord "$dmg" && break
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
[[ -x "$mount/Allow SermonRecord to Open.command" ]] || { echo "error: the helper is missing or can't run"; exit 1; }
[[ $(ls "$mount/Bitfocus Companion" | wc -l) -eq 2 ]] || { echo "error: the Companion folder should hold the module and its readme"; exit 1; }
version=$(plutil -extract CFBundleShortVersionString raw "$mount/SermonRecord.app/$plist")
[[ "$version" == "$(scripts/version.sh "${RELEASE_TAG:-}")" ]] || { echo "error: the app in the disk image has version $version"; exit 1; }
echo "Disk image OK: version $version, build $(plutil -extract CFBundleVersion raw "$mount/SermonRecord.app/$plist"), $(lipo -archs "$mount/SermonRecord.app/Contents/MacOS/SermonRecord"), $(du -h "$dmg" | cut -f1 | tr -d ' ')"
