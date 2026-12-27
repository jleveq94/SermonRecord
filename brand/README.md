# SermonRecord brand

![Brand guide](brand-guide.png)

The mark is a round badge with an open Bible. A cross rises from it, with sound bars on both sides.

| File | Use it for |
| --- | --- |
| `logo-wide-on-light`, `logo-wide-on-dark` | Websites, documents and slides |
| `logo-stacked-on-light`, `logo-stacked-on-dark` | Square or tall spaces |
| `mark-on-light`, `mark-on-dark` | Next to text that already says SermonRecord |
| `mark-one-color-black`, `mark-one-color-white` | One-color printing, stamps and engraving |
| `app-icon` | The app, profile pictures and small sizes |
| `web-banner` | Link previews, 1280 x 640 |

The logos and marks have a see-through background. "On light" is for light backgrounds and "on dark" is for dark ones. Use the SVG where you can, because it stays sharp at any size, and the PNG elsewhere.

## Colors

| Name | Value | Use |
| --- | --- | --- |
| Burgundy | `#4A1F2B` | Dark background and app icon, and the badge and "Sermon" on light |
| Cream | `#F8F2EA` | Light background, and the badge on dark |
| White | `#FFFFFF` | "Sermon" on dark |
| Honey | `#E3B27A` | "Record" on dark |
| Copper | `#96582A` | "Record" on light |

The fonts are [Marcellus](https://fonts.google.com/specimen/Marcellus) for "Sermon" and headings, and [Josefin Sans](https://fonts.google.com/specimen/Josefin+Sans) for "Record" and longer text. The letters in the logo files are shapes, so the fonts aren't needed to show them.

## In the app

The app uses these colors and fonts through `Sources/SermonRecord/Theme.swift`, with darker pages when the Mac is in dark mode. Red, yellow and green are kept for recording, warnings and sound levels.

## When the logo changes

`Resources/AppIcon.png` is a copy of `app-icon.png`. The Companion module has its own small copies in `companion-module/src/logo.js` and `companion-module/companion/logo.png`. The app draws its own badge in `Theme.swift`, and the installer's background is in `installer`.
