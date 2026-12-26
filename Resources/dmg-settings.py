# Window layout of the installer disk image, read by dmgbuild from the project folder.
files = ["build/SermonRecord.app"]
symlinks = {"Applications": "/Applications"}
icon = "build/SermonRecord.app/Contents/Resources/AppIcon.icns"
background = "Resources/dmg-background.png"
window_rect = ((200, 200), (600, 400))
default_view = "icon-view"
icon_size = 128
text_size = 14
icon_locations = {"SermonRecord.app": (150, 190), "Applications": (450, 190)}
