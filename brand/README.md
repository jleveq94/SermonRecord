# SermonRecord brand

![Brand guide](brand-guide.png)

The mark is a church with a steeple and a cross. The dot in it is the dot of a record button.

| File | Use it for |
| --- | --- |
| `logo-wide-on-light`, `logo-wide-on-dark` | Websites, documents and slides |
| `logo-stacked-on-light`, `logo-stacked-on-dark` | Square or tall spaces |
| `mark-on-light`, `mark-on-dark` | Next to text that already says SermonRecord |
| `mark-one-color-black`, `mark-one-color-white` | One-color printing, stamps and engraving |
| `app-icon` | The app, profile pictures and small sizes |
| `web-banner` | Link previews, 1280 x 640 |
| `companion-keys` | Button images for Bitfocus Companion, 72 x 72 |

The logos and marks have a see-through background. "On light" is for light backgrounds and "on dark" is for dark ones. Use the SVG where you can, because it stays sharp at any size, and the PNG elsewhere.

## Colors

| Name | Value | Use |
| --- | --- | --- |
| Chapel Maroon | `#681F36` | Dark background and app icon, and the logo on light |
| Warm Gold | `#E8BD78` | The mark on dark |
| Parchment | `#F7F3E9` | Light background |
| Recorder Ink | `#2C171F` | Very dark background |
| Cream | `#FFF6E8` | The name on dark |

The font is [Cormorant Garamond](https://fonts.google.com/specimen/Cormorant+Garamond), Semibold for "Sermon" and headings and Semibold Italic for "Record". Everything else uses the system's own sans-serif. The letters in the logo files are shapes, so the font isn't needed to show them.

## Companion button images

The SermonRecord module has ready-made buttons with the REC and STOP images. SermonRecord has no Companion controls for pause, markers, playback or export, so those images are only pictures.

## In the app

The app uses these colors and fonts through `Sources/SermonRecord/Theme.swift`, with darker pages when the Mac is in dark mode. Red, yellow and green are kept for recording, warnings and sound levels.

## When the logo changes

`Resources/AppIcon.png` is a copy of `app-icon.png`. The Companion module has its own small copies in `companion-module/src/logo.js`, along with two of the button images, and `companion-module/companion/logo.png`. The app draws its own mark in `Theme.swift`, and the installer's background is in `installer`.
