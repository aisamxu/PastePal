# PastePal

PastePal is a lightweight, native macOS clipboard manager with text and image
history. It lives in the menu bar, remembers what you copy, and lets you paste
an earlier clipping with a keyboard shortcut or from the menu.

PastePal is a macOS-only fork of the MIT-licensed
[Flycut](https://github.com/TermiT/Flycut) project, built with Objective-C and
AppKit.

## Features

- Text and image clipboard history in a single timeline
- Global hotkey (Shift-Command-V by default) with a continuously scrolling
  multi-row bezel
- Light, dark, or Follow System bezel appearance, transparency, and bezel
  behavior settings (Preferences > Appearance)
- Live search plus All, Text, Images, Links, and Favorites filters, switchable
  with the Left and Right arrow keys
- Per-filter selection memory: reopening the bezel returns to the item you last
  picked, each filter restores its own last selection, and the bezel reopens on
  the last filter you used
- A newly copied clipping is selected the next time the bezel opens, even when
  the last filter would hide it (the bezel then falls back to All)
- Sticky bezel (no Command key needed once open) is on by default
- Optional wraparound navigation with Up/Down (first and last items adjacent)
- Image rows with a thumbnail on the left and two right-aligned lines of
  information: pixel dimensions, then format and byte size; a side preview of
  images, text, and links with source and paste/favorite/delete actions
- Favorites are a flag on a history clipping rather than separate storage:
  `F` toggles it, the Favorites filter shows flagged entries, and Clear keeps
  them
- English and Simplified Chinese interfaces with an in-app language switch
  (PastePal restarts to apply the change)
- Image deduplication by SHA-256: copying the same image again moves it to the top
- One sliding-window limit for text and images (`rememberNum`, 40 by default)
- Configurable image storage cap (500 MB by default) and a 50 MB per-image limit
- Favorites are never removed automatically and do not count against
  `rememberNum` or the image storage cap
- Fully local: no iCloud/CloudKit, no network sync, no analytics

## Requirements

- macOS 10.13 or later
- Accessibility permission so PastePal can paste into other applications

## Installation

Build from source with Xcode (see [Development](#development)), or download the
DMG from the GitHub Releases page when a release is available.

PastePal is distributed as a Developer ID signed, Apple-notarized build. On
first launch:

1. Open the DMG and drag PastePal to Applications.
2. Open PastePal normally. No right-click or quarantine workaround is needed;
   the app and the DMG are notarized and stapled.
3. Grant Accessibility permission when prompted (System Settings > Privacy &
   Security > Accessibility).
4. If PastePal needs to control other applications, also allow Automation when
   prompted.

You can verify the download before installing:

```sh
shasum -a 256 -c PastePal-1.3.3.dmg.sha256
codesign --verify --deep --strict --verbose=2 /Applications/PastePal.app
xcrun stapler validate /Applications/PastePal.app
spctl --assess --type execute --verbose=4 /Applications/PastePal.app
```

The 1.0.0 release was ad-hoc signed, so upgrading changes the app's code
identity. macOS may ask for Accessibility and Automation permission again. If
pasting stops working, reset and re-grant the permissions:

```sh
tccutil reset Accessibility io.github.aisamxu.PastePal
tccutil reset AppleEvents io.github.aisamxu.PastePal
```

Then turn the PastePal login item off and on again in System Settings.

## Usage

- Copy normally. PastePal records text and images in the background.
- Press Shift-Command-V to open the bezel. It reopens at the clipping you
  selected or pasted last. Use Up/Down (or `j`/`k`) to browse, Left/Right to
  switch filters, Return to paste, Space to preview the selected clipping, `F` to
  toggle favorite on the selection, Backspace to delete it, and Esc to clear the
  search or close. After a new copy arrives, the next bezel opens on the newest
  clipping.
- Click a filter or type in the search field to narrow the list. Command-1
  through Command-9 (Command-0 for the tenth row) paste the corresponding
  visible row directly.
- Press `/` (or the configured focus-search shortcut in Preferences > Hotkeys)
  to jump into the search field. Search ignores case and matches text, image
  descriptions, and source app names.
- Press Command-, or choose Preferences from the menu for settings, including
  the interface language (Follow System, Simplified Chinese, or English).
- The menu-bar menu lists recent clippings. Option-click the menu-bar icon to
  pause or resume clipboard tracking.
- See [help.md](help.md) for the complete keyboard reference.

### Images

PastePal captures clipboard images as PNG, TIFF, JPEG, or HEIC. When a copy
contains both text and an image, the text is recorded instead.

- Images follow the same `rememberNum` sliding window as text, except that
  favorited entries do not count toward the limit.
- Duplicate images are detected by SHA-256 and moved to the top instead of
  being stored twice; the favorite flag is kept.
- The image storage limit (Preferences > General) defaults to 500 MB. When it
  is exceeded, the oldest images that are not favorites are removed until the
  limit is met.
- A single image larger than 50 MB is skipped.
- Clearing history removes unfavorited entries and deletes image files that are
  no longer referenced; favorited entries and their image files stay.
- Favorites are exempt from automatic cleanup, so actual disk usage can exceed
  the configured limit.
- Images do not expire based on age.

## Privacy

PastePal keeps history on the local Mac. Text and image metadata are stored in
the app's user defaults; image files are stored in
`~/Library/Application Support/PastePal/Images/`. PastePal does not sync to
iCloud, does not use CloudKit, and does not send clipboard data anywhere.

## Development

PastePal requires a full Xcode installation to build. The repository uses
GitHub Actions on macOS runners for compilation and tests; local development can
use Xcode or `xcodebuild`:

```sh
xcodebuild \
  -project PastePal.xcodeproj \
  -scheme PastePal \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  test
```

Localization resources live in `English.lproj` and `zh-Hans.lproj`:
`Localizable.strings`, `InfoPlist.strings`, `ShortcutRecorder.strings`, and a
translated `MainMenu.xib`. The language preference is stored in
`preferredLanguage` and is applied at launch by `main.m` through
`AppleLanguages`.

The project has three targets:

| Target | Purpose |
| --- | --- |
| `PastePal` | Menu-bar application |
| `PastePalHelper` | Login-item helper |
| `PastePalTests` | Unit tests for clipping, store, operator, and image storage |

See [docs/architecture.md](docs/architecture.md) for the engine, persistence
format, and image storage design. `.github/workflows/ci.yml` runs on every pull
request; `.github/workflows/release.yml` builds, Developer ID signs, notarizes,
and staples the app and DMG when a `v*` tag is pushed. Tag builds fail if the
signing or notarization credentials are missing.

## License

PastePal is distributed under the MIT License. See [LICENSE](LICENSE) and
[NOTICE](NOTICE) for the original Flycut and Jumpcut attribution. Third-party
library credits are listed in [acknowledgements.txt](acknowledgements.txt).
