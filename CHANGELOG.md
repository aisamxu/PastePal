# Changelog

All notable changes to PastePal are documented here. The project follows
[Semantic Versioning](https://semver.org/).

## 1.3.5 - 2026-12-14

### Fixed

- In the image grid, Up/Down now moves through every item one by one,
  including the right column (0 → 1 → 2 → 3 …).

### Changed

- Bezel rows and image-grid cards now use fixed visible-slot virtualization,
  so scrolling, filtering, and searching reuse a small fixed set of views
  instead of rebuilding content. This removes the duplicate-layer cleanup
  workaround and lowers bezel CPU usage.
- Bezel layout and viewport math moved to a pure calculation layer, redundant
  rebuilds and layout passes were removed, and row display data is cached to
  avoid repeated text/URL/date scans.
- Image thumbnails and previews now load asynchronously off the main thread
  with request coalescing, cancellation, and separate caches per size, keeping
  the bezel responsive and preventing large previews from evicting thumbnails.
- Search input is debounced for 120 ms, skips unchanged queries, applies
  clearing immediately, stays IME-safe while text is marked, and flushes
  pending input before navigation, commit, cancel, or ending editing.
- Bezel selection memory now uses runtime clipping identifiers instead of
  copying full text contents.

## 1.3.4 - 2026-12-14

### Fixed

- Switching the bezel filter (Text, Images, or Links) no longer crashes on
  macOS 27; recycled row and grid views were released too many times while
  rebuilding the bezel content.

## 1.3.3 - 2026-12-14

### Added

- The bezel remembers the active filter (All, Text, Images, Links, or
  Favorites), not just the selected item per filter, and reopens on it.
- After a new clipping is copied, the next bezel open selects that clipping at
  row 1. If the remembered filter would hide it, the bezel falls back to All.
- The preview's favorite button now reads Unfavorite for an already-favorited
  clipping.
- Image rows show pixel dimensions on the first line and format plus byte size
  on the second, with the thumbnail on the left and both lines right-aligned;
  the source app name and `Image` prefix are gone.

### Changed

- Image-grid cards show only the image; the timestamp overlay is gone.
- Favorites are a flag on a history clipping instead of a separate store.
  Pressing F or the preview button toggles the flag; the Favorites filter shows
  flagged entries in the normal timeline, and Clear removes only unfavorited
  entries.
- Favorites no longer count toward `rememberNum` or the image storage cap and
  are never removed automatically. The separate favorites-count setting in
  Preferences > General is removed.
- The focus-search shortcut moved from Appearance to the Hotkeys tab.
- Sticky bezel is on by default for new installations.
- `Flycut` is now the first library listed in the acknowledgements, and the
  early-feedback thank-you paragraph is removed.

### Notes

- The persistence format is now 0.9: one `jcList`, with `Favorite = YES` on
  favorited entries. Existing 0.8 data (`favoritesList`) is merged into the
  single history by content on first load, then saved as 0.9.

## 1.3.2 - 2026-12-14

### Changed

- The bezel now shares a 760-point width and a 600-point height across the
  list, search, and image grid. Search height adapts to the result count and
  opens at 280 points when there are no results.
- Opening the preview adds 300 points to the right (1060 × 600) instead of
  narrowing and reflowing the list. The width change animates over 160 ms
  ease-out and respects Reduce Motion; search and filter changes hide the
  preview immediately.
- Space now previews text and link clippings as well as images. Long text is
  cut at the last visible line with an ellipsis, and input is capped at 20,000
  characters.
- The bezel returns to the two-line list from the design: a primary line, a
  source/kind/size line, a 60 × 36 thumbnail before the timestamp, and the
  favorites star. The footer item count is removed, so the list fills the
  whole panel, and the Images filter uses a two-column grid again.
- The selected row uses a low-saturation accent fill with a 1-point inset
  outline and an 8-point corner radius; the accent follows the macOS accent
  color. Hovering uses a neutral gray fill without an outline. Selection
  changes fade in over 120 ms and out over 100 ms, and Reduce Motion disables
  the transition. Text and icons keep their normal colors in every state.
- The Bezel settings (long-text truncation, row density, source icons,
  auto-scrolling, and the focus-search shortcut) moved onto the Appearance tab;
  the separate Bezel tab is gone.
- The transparency slider now reaches a fully transparent bezel: below the
  default, the vibrancy layer fades together with the gradient, so the content
  behind the panel shows through. The default appearance is unchanged.
- The header filter now uses a restrained translucent pill that blends with
  the panel, with only the selected segment slightly lighter, so it no longer
  competes with the selected row. The list replaces the system scroller with a
  3-point floating indicator that appears only while scrolling, shows how much
  of the list is visible, and fades out after 0.9 seconds of inactivity.

## 1.3.1 - 2026-12-14

### Changed

- The selected row uses a subtle neutral gray outline with a soft glow instead
  of a solid blue gradient, which looked heavy on tall image rows.

## 1.3.0 - 2026-12-14

### Fixed

- Releasing the hotkey pastes only once; the same clipping was previously
  pasted twice.
- Memory no longer grows while searching or refreshing the bezel: row views are
  reused instead of being recreated on every rebuild, and the image cache is
  bounded by decoded pixel size.
- Clicking a row, empty space, the filter control, or a preview button now ends
  search editing instead of leaving the search field focused.
- The search field no longer draws the system focus ring over the bezel.

### Changed

- The bezel is narrower (600 × 642) and the footer with the clipping count is
  gone. The list fills the space below the header.
- Images are shown as single-column rows that take one to three standard row
  heights depending on their aspect ratio, with dimensions, format, and byte
  size below each image. The two-column image grid is gone.
- Multi-line text rows end the first line with an ellipsis.
- Preferences > Bezel no longer shows the fixed-viewport note or the focus
  search hint.

## 1.2.0 - 2026-12-14

### Fixed

- The "Wraparound bezel" preference works again: with it enabled, Up/Down
  (and `j`/`k`) wrap between the first and last clipping.

### Added

- A bezel appearance setting (Preferences > Appearance) with Follow System,
  Light, and Dark. Follow System is the default and tracks the macOS
  appearance; the transparency slider works in both light and dark.
- The bezel remembers the selection per filter: reopening returns to the item
  you selected or pasted last, and switching filters restores that filter's
  last selection.
- Left and Right arrow keys switch between the All, Text, Images, Links, and
  Favorites filters.

### Changed

- The bezel is narrower: 800 × 642, or 1088 × 642 with the 288-point image
  preview.

## 1.1 - 2026-12-11

### Added

- Multi-row bezel showing ten clippings at a time, with continuous scrolling,
  live case-insensitive search, and All/Text/Images/Links/★ Favorites filters.
- Image grid and side preview with dimensions, format, byte size, source app,
  timestamp, and Paste/Favorite/Delete actions.
- Keyboard navigation: Up/Down or `j`/`k`, Page Up/Down, Home/End, Return,
  Space, `F`, Backspace, Esc, `/` to focus search, and Command-1 through
  Command-0 to paste a visible row directly.
- A new Bezel preferences tab for long-text truncation, row density, source
  icons, auto-scrolling, and the focus-search shortcut.
- English and Simplified Chinese interfaces, including a Language menu in
  Preferences > General. Changing the language restarts PastePal to apply it.
- `PastePalBezelModel`, `PastePalBezelFocusState`, and `PastePalClipping+Bezel`
  with unit tests for filtering, search, links, navigation, highlighting, and
  modifier-release behavior.

### Changed

- `BezelWindow` is now a code-built, non-activating panel with a fixed 872 × 642
  layout, an 800 + 320 image preview, a 438-point search state, and a 302-point
  empty state.
- The bezel no longer shows page numbers or a width/height slider; Appearance
  keeps transparency and menu-bar icon options only.
- All application, engine, and UI names use the PastePal prefix.
- The app copyright is now "Copyright © 2026 PastePal contributors."

## 1.0.1 - 2026-12-04

### Changed

- Release builds are signed with a Developer ID Application certificate, use
  the hardened runtime, and include a secure timestamp.
- The app and the DMG are notarized by Apple and stapled, so first launch no
  longer requires right-clicking the app or removing the quarantine attribute.
- The login-item helper's version and build number are stamped from the main
  app during release, keeping the bundled helper in sync.

### Notes

- Upgrading from the ad-hoc signed 1.0.0 build changes the app's code identity.
  macOS may ask for Accessibility and Automation permissions again, and the
  login item may need to be turned off and on.

## 1.0.0 - 2026-11-17

Initial PastePal release, based on a snapshot of the upstream Flycut `master`
branch. The application is macOS-only and keeps history entirely on the local
Mac.

### Added

- Menu-bar clipboard history with the translucent bezel, search, favorites,
  merge, delete, and clear.
- Image clipboard history in the same timeline as text, with PNG, TIFF, JPEG,
  and HEIC capture and pasteboard output.
- SHA-256 image deduplication: copying an existing image moves it to the top of
  the history without storing a second copy.
- Unified `rememberNum` sliding window for text and images, plus a configurable
  image storage cap (500 MB by default) and a 50 MB per-image limit.
- Image thumbnails in the menu and a large preview with dimensions, format, and
  byte size in the bezel.
- Mark-and-sweep cleanup that removes unreferenced image files after delete,
  clear, and capacity eviction. Favorites are never removed automatically.
- Unit tests for clipping equality, image storage, deduplication, eviction,
  favorites protection, and persistence.
- GitHub Actions CI and an ad-hoc signed DMG release workflow with SHA-256
  checksums.

### Changed

- Renamed the application, targets, preferences domain, and bundle identifiers
  to PastePal.
- New application icon and monochrome menu-bar template icons.
- Persistence format extended to version 0.8 to store image metadata; version
  0.7 text-only data remains readable.

### Removed

- All iOS targets, iOS-only dependencies, and iOS build configuration.
- iCloud/CloudKit synchronization and related preferences and entitlements.
- App Store, notarization, and Developer ID release automation.
