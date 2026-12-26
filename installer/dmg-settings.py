# Window layout of the installer disk image, read by dmgbuild from the project folder.
HELPER = "Allow SermonRecord to Open.command"
COMPANION = "Bitfocus Companion"
files = ["build/SermonRecord.app", "installer/" + HELPER, "build/" + COMPANION]
symlinks = {"Applications": "/Applications"}
icon = "build/SermonRecord.app/Contents/Resources/AppIcon.icns"
background = "installer/dmg-background.png"
window_rect = ((200, 140), (640, 540))
default_view = "icon-view"
icon_size = 96
text_size = 13
icon_locations = {
    "SermonRecord.app": (160, 140),
    "Applications": (480, 140),
    HELPER: (160, 360),
    COMPANION: (480, 360),
}
