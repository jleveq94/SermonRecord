#!/bin/bash
# Tries the installer disk image the way a volunteer would. Replaces SermonRecord in Applications, so it only runs in CI.
set -euo pipefail
[[ -n "${CI:-}" ]] || { echo "error: only for CI, because it changes /Applications"; exit 1; }
cd "$(dirname "$0")/.."
app=/Applications/SermonRecord.app

# The window that people see must show its background, with the arrow and the steps.
mkdir -p build/screenshots
hdiutil attach -quiet build/SermonRecord.dmg
open /Volumes/SermonRecord
spot=$(mktemp -d)/spot.bmp
shown=no
for _ in $(seq 10); do
  sleep 2
  # An empty place in the window. The background there is (247, 243, 233), and a window without one is white.
  screencapture -x -R 230,250,8,8 -t bmp "$spot"
  color=$(python3 -c 'import sys; d = open(sys.argv[1], "rb").read(); p = int.from_bytes(d[10:14], "little"); print(d[p + 2], d[p + 1], d[p])' "$spot")
  read -r red green blue <<<"$color"
  if ((red > 235 && green > 230 && blue > 215 && blue < 245)); then shown=yes; break; fi
done
screencapture -x build/screenshots/installer.png
hdiutil detach -quiet -force /Volumes/SermonRecord || true
[[ $shown == yes ]] || { echo "error: the installer window has no background (color $color)"; exit 1; }
echo "Installer window OK: the background is shown"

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
