#!/bin/bash
# Packs build/SermonRecord.app, the helper that allows it to open, the readme and both Companion modules into build/SermonRecord.dmg, then opens the image and checks the app inside.
# Needs dmgbuild 1.6.7 or later (pip install 'dmgbuild>=1.6.7'), because the background is missing on macOS 15 with older ones, and Node.js if a Companion module hasn't been packaged yet.
set -euo pipefail
cd "$(dirname "$0")/.."
dmg=build/SermonRecord.dmg

for folder in companion-module ccb-companion-module; do
  compgen -G "$folder/*-Companion-Module-*.tgz" >/dev/null || (cd "$folder" && npm ci && npm run package)
done
extras="build/Bitfocus Companion"
rm -rf "$extras"
mkdir -p "$extras"
cp companion-module/SermonRecord-Companion-Module-*.tgz "$extras/"
cp companion-module/README.txt "$extras/SermonRecord-Companion-Module-README.txt"
cp ccb-companion-module/Church-Community-Builder-Companion-Module-*.tgz "$extras/"
cp ccb-companion-module/README.txt "$extras/Church-Community-Builder-Companion-Module-README.txt"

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
[[ -s "$mount/Read Me First.txt" ]] || { echo "error: the readme is missing"; exit 1; }
for name in SermonRecord Church-Community-Builder; do
  module=$(compgen -G "$mount/Bitfocus Companion/$name-Companion-Module-[0-9]*.tgz") || { echo "error: the $name module is missing"; exit 1; }
  tar tzf "$module" | grep -x pkg/companion/manifest.json >/dev/null || { echo "error: the $name module is incomplete, or there is more than one"; exit 1; }
  [[ -s "$mount/Bitfocus Companion/$name-Companion-Module-README.txt" ]] || { echo "error: the readme of the $name module is missing"; exit 1; }
done
# The release checks that it attaches nothing that is missing here.
(cd "$mount" && ls *.txt *.command "Bitfocus Companion") > build/disk-image-files.txt
version=$(plutil -extract CFBundleShortVersionString raw "$mount/SermonRecord.app/$plist")
[[ "$version" == "$(scripts/version.sh "${RELEASE_TAG:-}")" ]] || { echo "error: the app in the disk image has version $version"; exit 1; }
echo "Disk image OK: version $version, build $(plutil -extract CFBundleVersion raw "$mount/SermonRecord.app/$plist"), $(lipo -archs "$mount/SermonRecord.app/Contents/MacOS/SermonRecord"), $(du -h "$dmg" | cut -f1 | tr -d ' ')"
