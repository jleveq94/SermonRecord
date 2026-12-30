#!/bin/bash
# Tries the installer disk image the way a volunteer would. Replaces SermonRecord in Applications, so it only runs in CI.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "error: only for CI, because it changes /Applications"; exit 1; }
cd "$(dirname "$0")/.."
app=/Applications/SermonRecord.app

# A picture of the window that people see, to look at later.
mkdir -p build/screenshots
if hdiutil attach -quiet build/SermonRecord.dmg && open /Volumes/SermonRecord; then
  sleep 5
  screencapture -x build/screenshots/installer.png || echo "no picture of the installer"
fi
hdiutil detach -quiet -force /Volumes/SermonRecord || true

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" build/SermonRecord.dmg
finish() { pkill -f "$app" || true; rm -rf "$app"; hdiutil detach -quiet -force "$mount"; }
trap finish EXIT
helper="$mount/Allow SermonRecord to Open.command"
fail() { echo "error: $1"; exit 1; }
marked() { xattr -r "$app" 2>/dev/null | grep com.apple.quarantine >/dev/null; }
mark() { xattr -wr com.apple.quarantine "0081;00000000;Safari;" "$app"; }
running() { for _ in $(seq 20); do pgrep -f "$app/Contents/MacOS" >/dev/null && return; sleep 0.5; done; return 1; }

rm -rf "$app"
"$helper" || fail "the helper couldn't install the app"
running || fail "the helper didn't open the app"
pkill -f "$app"; sleep 1

mark; marked || fail "the test couldn't mark the app as downloaded"
"$helper" || fail "the helper failed on an app that was dragged in"
! marked || fail "the app is still marked as downloaded"
running || fail "the allowed app didn't open"
pkill -f "$app"; sleep 1

plutil -replace CFBundleShortVersionString -string 9.9 "$app/Contents/Info.plist"
"$helper" && fail "the helper accepted a different version"
plutil -replace CFBundleShortVersionString -string "$(plutil -extract CFBundleShortVersionString raw "$mount/SermonRecord.app/Contents/Info.plist")" "$app/Contents/Info.plist"
echo tampered >> "$app/Contents/Resources/THIRD_PARTY_NOTICES.md"; mark
"$helper" && fail "the helper allowed an altered app"
marked || fail "the helper cleared the mark on an altered app"
echo "Helper OK: installs, allows and opens the app, and refuses an altered one"
