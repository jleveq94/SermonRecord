# Window layout of the installer disk image, read by dmgbuild from the project folder.
HELPER = "Allow SermonRecord to Open.command"
README = "Read Me First.txt"
COMPANION = "Bitfocus Companion"
files = ["build/SermonRecord.app", "installer/" + HELPER, "installer/" + README, "build/" + COMPANION]
symlinks = {"Applications": "/Applications"}
icon = "build/SermonRecord.app/Contents/Resources/AppIcon.icns"
background = "installer/dmg-background.png"
window_rect = ((200, 140), (760, 540))
default_view = "icon-view"
icon_size = 96
text_size = 13
icon_locations = {
    "SermonRecord.app": (220, 140),
    "Applications": (540, 140),
    HELPER: (145, 360),
    README: (380, 360),
    COMPANION: (615, 360),
}
