#!/bin/bash
# SermonRecord isn't notarized by Apple, so macOS blocks it after a download. This removes the "downloaded" mark
# from SermonRecord only, after checking that the app is complete and unaltered. No other security setting changes.
app=/Applications/SermonRecord.app
source="$(cd "$(dirname "$0")" && pwd)/SermonRecord.app"

stop() { printf '\n%s\n\nYou can close this window.\n' "$1"; exit 1; }
version() { /usr/bin/plutil -extract CFBundleShortVersionString raw "$1/Contents/Info.plist" 2>/dev/null; }

echo
if [[ ! -d "$app" ]]; then
  [[ -d "$source" ]] || stop "SermonRecord isn't in Applications yet. Drag it there first, then try again."
  echo "Copying SermonRecord to Applications…"
  /usr/bin/ditto "$source" "$app" || stop "SermonRecord couldn't be copied. Ask someone with an administrator account on this Mac."
elif [[ -d "$source" && "$(version "$source")" != "$(version "$app")" ]]; then
  stop "Applications has SermonRecord $(version "$app"), but this disk has $(version "$source"). Quit SermonRecord, drag the new one onto Applications, choose Replace, then try again."
fi

[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null)" == org.sermonrecord.app ]] &&
  /usr/bin/codesign --verify --strict "$app" 2>/dev/null ||
  stop "This copy of SermonRecord is damaged or was changed. Download it again."

/usr/bin/xattr -dr com.apple.quarantine "$app" 2>/dev/null
/usr/bin/xattr -r "$app" 2>/dev/null | grep -q com.apple.quarantine &&
  stop "macOS didn't allow the change. Open SermonRecord, then choose System Settings > Privacy & Security > Open Anyway."

/usr/bin/open "$app" || stop "SermonRecord is allowed now, but didn't open. Open it from Applications."
printf 'Done. SermonRecord is open, and will open normally from now on.\n\nYou can close this window.\n'
