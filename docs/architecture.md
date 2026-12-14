# Architecture

PastePal is a macOS menu-bar application written in Objective-C with AppKit. It
is a renamed and slimmed-down fork of Flycut. The clipboard engine follows the
upstream design, but every application class, file, and preference-domain name
now uses the PastePal prefix so new UI code never depends on the old branding.

## Targets

| Target | Product | Role |
| --- | --- | --- |
| `PastePal` | `PastePal.app` | Menu-bar application (`LSUIElement=1`) |
| `PastePalHelper` | `PastePalHelper.app` | Login-item helper embedded in `Contents/Library/LoginItems` |
| `PastePalTests` | `PastePalTests.xctest` | Logic tests; compiles the engine sources directly |

All targets use manual reference counting (MRC). There are no iOS targets.

## Clipboard capture

`AppController` polls `NSPasteboard` with a one-second timer. A copy is ignored
when the pasteboard's `changeCount` has not changed or tracking is disabled
(Option-click on the menu-bar icon).

Text has priority: `NSStringPboardType` is checked first, so an application that
puts both text and a TIFF representation on the pasteboard is recorded as text.
Only when no string is available does PastePal look for `public.png`,
`public.tiff`, `public.jpeg`, then `public.heic`.

Text is read on a background queue; images are read, size-checked, hashed, and
parsed on a background queue as well. Before committing a result, the main
thread verifies that the pasteboard `changeCount` still matches the value
captured when the read started. The store and UI are only modified on the main
thread.

When PastePal writes its own clipping to the pasteboard (`pbBlockCount`), the
next poll is suppressed so PastePal does not re-record its own paste.

## Data model

`PastePalClipping` represents both kinds of history entries:

- `clipKind`: `PastePalClipKindText` or `PastePalClipKindImage`.
- Text: `contents`, type, and display string, as in Flycut.
- Image: `imageHash` (SHA-256 hex), `imageFile` (file name on disk),
  `imageUTI`, pixel dimensions, and byte size. `contents` holds a human-readable
  display string such as `Image 1920×1080 · PNG · 1.2 MB`.
- `favorite`: whether the clipping is favorited. It is a flag on the history
  entry, not a separate store.

Equality is kind-aware: text clippings compare `contents`, while image clippings
compare `imageHash`. This prevents two different images with the same placeholder
text from being deduplicated; the favorite flag deliberately does not take part
in equality.

## History store

`PastePalStore` is an array of clippings ordered newest first. Insertion always
happens at index 0. A single `clippingStore` holds the whole history; there is no
favorites store and no temporary store switching.

The `rememberNum` sliding window counts only unfavorited entries: when the
non-favorite count exceeds `rememberNum`, the oldest unfavorited clipping is
deleted, so the total history can be larger than `rememberNum`. Favorites are
never evicted automatically, and `clearNonFavorites` (used by the menu's Clear
action) deletes only unfavorited entries. `mergeList` merges only unfavorited
text clippings into one entry.

## Image storage

`PastePalImageStore` owns image files:

- Root directory:
  `~/Library/Application Support/PastePal/Images/` (resolved through
  `NSSearchPathForDirectoriesInDomains`).
- File name: `<sha256>.<ext>`, where the extension is derived from the UTI
  (`png`, `tiff`, `jpeg`, `heic`, or `img` for unknown types).
- Writes are atomic (`NSDataWritingAtomic`) and serialized on a private serial
  queue. Writing the same hash twice reuses the existing file.
- Thumbnails and previews are produced with ImageIO's
  `CGImageSourceCreateThumbnailAtIndex`, so large originals are not fully
  decoded. The bezel queries an in-memory cache first and otherwise requests an
  asynchronous decode on background queues (serial high/low priority queues cap
  concurrency at two and keep previews ahead of thumbnails). Image creation,
  cache insertion, and callbacks happen on the main thread. Concurrent requests
  for the same hash and pixel size share one decode; cancelling removes the
  waiter, and a cancelled in-flight result is discarded without writing cache
  entries or invoking callbacks.
- Thumbnails are cached in separate `NSCache` buckets by use and pixel size
  (menu 32 px, row 120 px, grid 600 px, preview 1000 px) keyed by
  `hash:size`, with independent count and byte cost limits so previews do not
  evict grid thumbnails. Cached `NSImage` objects are treated as immutable (the
  menu copies a thumbnail before changing its display size).
- The synchronous `thumbnailForClipping:maxPixelSize:` and
  `imageForClipping:maxPixelSize:` methods remain for compatibility, and the
  menu continues to use the synchronous 32 px thumbnail path.
- Pasted representations are generated from the original data where possible;
  other formats are encoded with ImageIO (JPEG/HEIC quality 0.9). At most one
  encoded representation set is cached to bound memory use.

Image binaries are never written to `NSUserDefaults`.

### Deduplication and retention

- Image deduplication is mandatory and independent of the text
  `removeDuplicates` preference. If the hash already exists in history, the
  existing entry is moved to the top and its favorite flag is kept.
- The unified `rememberNum` window can evict images when text is inserted; every
  operator-level insertion therefore runs a mark-and-sweep afterwards. The
  window counts only unfavorited entries, so a favorite image cannot be evicted
  by inserting history items.
- A separate byte cap (`imageHistoryMaxBytes`, default 500 MB) counts only
  unfavorited images. When exceeded, the oldest non-favorite images are removed
  until the total fits; favorites do not count toward the cap.
- `imageMaxItemBytes` (default 50 MB) causes oversized clipboard images to be
  skipped before they are written to disk.
- Mark-and-sweep collects hashes from the single history store and deletes
  image files that are not referenced. Because all writes and sweeps run
  serially on the main thread, no grace period is needed. Favorites therefore
  protect their files from deletion.
- There is no time-based expiration.

## Persistence

History is stored in `NSUserDefaults` under the `store` key as a hand-written
dictionary, as in Flycut. PastePal writes format version `0.9`:

- `version`, `rememberNum`
- `jcList`: one array of clipping dictionaries, newest first
- Text entries: `Contents`, `Type`, `Position`, `AppLocalizedName`,
  `AppBundleURL`, `Timestamp`
- Image entries additionally: `Kind = image`, `ImageHash`, `ImageFile`,
  `ImageUTI`, `PixelWidth`, `PixelHeight`, `ByteSize`
- Favorited entries only: `Favorite = YES`; unfavorited entries omit the key so
  the dictionary stays small

On load, an image entry whose file is missing is skipped instead of producing an
empty history item. After loading, the capacity limit is enforced and
unreferenced files are swept.

Version `0.8` data used two arrays, `jcList` (history) and `favoritesList`, plus
`favoritesRememberNum`. On the first load of 0.8 data, each `favoritesList`
entry is marked favorite and merged into `jcList` by content identity (text
`Contents`, image `ImageHash`): an entry already in history only gains the flag,
and a missing entry is appended at the oldest end. The next save writes 0.9, so
`favoritesList` and `favoritesRememberNum` disappear. Earlier text-only data
(0.7) remains readable through the same parsing path.

## Pasteboard output

For an image clipping, PastePal declares the formats it can produce in this
order: `public.png`, `public.tiff`, `public.jpeg`, `public.heic`. The first
format is the original data; the others are generated on demand. A format that
cannot be produced is omitted. PNG is declared first so receivers prefer a
lossless representation.

Text pasteboard output is unchanged from Flycut.

## User interface

- The status-bar icon is a monochrome template image, so macOS handles light and
  dark menu bars automatically.
- The menu lists recent clippings with a 32-pixel thumbnail for image entries.
- The image storage limit and the language menu are edited in
  Preferences > General. Their rows are added programmatically so the existing
  XIB does not need a risky structural change. The General tab no longer has a
  separate favorites-count setting: favorites do not count toward any limit.
- The focus-search shortcut lives on the Hotkeys tab, next to the main hotkey;
  it is added programmatically below the existing Main Hotkey row.

## Bezel window

`BezelWindow` is a borderless, non-activating `NSPanel` built entirely in code
(no nib). It becomes key so the search field can receive text, sits at the
screen-saver window level, and draws an `NSVisualEffectView` background with a
20-point corner radius and a gradient/highlight overlay. `bezelAlpha` affects
only the background layer, not the text.

The bezel appearance is stored in `bezelAppearance` (0 Follow System, 1 Light,
2 Dark) and edited in Preferences > Appearance. In Follow System mode the panel
does not pin an `NSAppearance`, so the controls track the macOS appearance and
`viewDidChangeEffectiveAppearance` re-applies the theme; Light and Dark pin
`VibrantLight` and `VibrantDark`. All custom-drawn colors go through two
helpers that return dark or light values, so row text, image rows, the empty
state, and the preview panel stay legible in both appearances. The visual
effect material switches between `NSVisualEffectMaterialDark` and
`NSVisualEffectMaterialLight`, and `bezelAlpha` maps onto a dark or warm-white
gradient.

The same Appearance tab also holds the bezel behavior settings: long-text
truncation, row density, source icons, and auto-scrolling. There is no separate
Bezel tab. The focus-search shortcut moved to the Hotkeys tab.

`bezelAlpha` drives both background layers. The gradient's opacity is
`0.97 * alpha^0.4`, and the vibrancy view fades below 0.25
(`effectAlpha = min(1, alpha / 0.25)`). The default value of 0.25 and anything
above it therefore look unchanged, while the slider's lightest position removes
the gradient and the vibrancy entirely, so the content behind the panel shows
through. Text is never faded.

The bezel uses one 760-point width for the list, grid, and search; only the
preview extends it to the right:

| State | Size |
| --- | --- |
| List | 760 × 600 |
| Image grid | 760 × 600 |
| Search with results | 760 × adaptive height |
| Search with no results | 760 × 280 |
| Preview open (image, text, or link) | 1060 × 600 (760 list + 300 preview) |

Search height is `72 + 16 + min(resultCount, maxRows) × rowHeight`, where the
16 points are the list insets above and below the rows. `maxRows` keeps only
complete rows that fit the 600-point base height (10 comfortable rows at 51
points, 11 compact rows at 43 points), and the result is clamped to 280–600.
Zero to three results therefore open at 280 points, and larger counts grow one
row at a time without exposing a half row.

Opening the preview keeps the list at exactly 760 points: the preview is
revealed from the right by widening the window to 1060 over 160 ms ease-out,
so the list neither narrows nor reflows. The left edge stays fixed and the
window shifts left as a whole only when the right edge would cross the
screen's visible frame. Closing reverses the width animation and clips the
preview away from the right; Reduce Motion applies the new frame immediately.
Search and filter changes hide the preview without animating, so the search
height follows the new result count at once.

The layout consists of a 72-point header (brand, search field, five-segment
filter: All, Text, Images, Links, ★ Favorites) and a scrolling list that fills
the rest of the panel; there is no footer. The list is an `NSScrollView` with a
flipped document view and manually laid-out `BezelRowView` rows (51 points
comfortable, 43 compact).
Row views are fixed slots rather than pooled and toggled with `setHidden:`:
two switched slot containers stay attached to the document view, one holding
18 list rows and the other 14 image-grid cards. Visible ranges plus a small
buffer of rows are mapped onto the slots with `index % capacity` using the
shared `PastePalBezelViewport` geometry; bound slots are updated in place and
slots outside the range are unbound (content, image, hover state, tracking
area, and frame cleared) without removing or hiding the view. Keeping views
attached and never hiding them avoids the repeated `NSViewBackingLayer`
insertion that previously required deduplicating the document view's
sublayers.
Text rows show an index, an optional source-app icon, a primary line, and a
secondary line with the source app, kind (Text/Link), and byte size. Image
rows put a 60 × 36 thumbnail on the left and two right-aligned lines of
information to its right: pixel dimensions (`%d × %d`) on the primary line,
then format and byte size on the secondary line; the source app and the
`Image` prefix are not shown. A favorite star appears under the timestamp.
Multi-line text ends the first line with an ellipsis so it is clear that more
content follows. Search highlighting on an image row is computed against the
displayed dimensions line rather than the full model string.

The five-segment filter is a custom-drawn `NSSegmentedControl`: the pill
background stays close to the panel tone, and only the selected segment is
lifted with a slightly brighter chip, so it never outshines the accent-filled
selected row. The system scroller is hidden and the list draws a 3-point
floating indicator at the right edge instead. It stays hidden at rest, appears
when a wheel/trackpad scroll or keyboard navigation actually moves the list,
sizes its thumb from the visible proportion of the content, and fades out
after 0.9 seconds without scrolling. The indicator ignores mouse hit-testing,
so clicking the edge still selects the row. Reduce Motion hides it without the
fade.

The selected row is drawn by its backing layer: the system accent color fills
the row at 20% alpha (12% in light mode) with a 1-point inset outline at 55%
(40%), an 8-point corner radius, and the normal text and icon colors. Hovering
paints a neutral gray fill with no outline. Selection changes fade in over
120 ms and out over 100 ms; the initial selection when the panel opens does not
animate, and Reduce Motion skips the transition. The accent color follows the
macOS accent-color setting.

The Images filter switches to a two-column grid of 240-point cards; each card
shows only the image thumbnail, with no timestamp or metadata overlay. Selected
cards use the same accent fill and 1-point outline as list rows. Space opens the
side preview for every clipping kind, with source/time metadata and
Paste/Favorite/Delete buttons.
Image entries show the full image. Text and link entries show up to 20,000
UTF-16 characters in the same 280-point media slot; text that does not fit is
cut at the last visible line and ends with an ellipsis. Arrowing between
entries updates the content in place without resizing the window. A cached
preview image appears immediately; on a cache miss the preview frame and
metadata appear first and a 1000 px image is requested asynchronously, replacing
only the preview image view when it arrives. Slots request 120 px (list) or
600 px (grid) thumbnails only while inside the viewport. Leaving the viewport,
rebinding a slot, closing the preview, or closing the window cancels the
matching request and invalidates its callback context; callbacks validate the
generation, current clipping, and current request token before applying. If an
image file is missing or fails to decode, the preview closes as before.

### Model and navigation

`PastePalBezelModel` owns the currently displayed store array, the filter, and
the query. It produces `filteredClippings` and maps visible slots back to real
store indices. `PastePalClipping+Bezel` supplies the single-line display string,
link detection, query matching, and highlight ranges; it does not change the
existing menu `displayString`.

Navigation clamps at the ends unless `wraparoundBezel` is enabled. Up/Down move
one filtered item at a time in both the list and the image grid, so the grid
walks images in reading order across both columns. Page Up/Down
move by one viewport. Left and Right switch to the previous/next filter and
clamp at All and ★ Favorites. Command-1 through Command-9 and Command-0 map the
visible row to a store index, so filters and search never paste the wrong item.

`AppController` keeps an in-memory selection memory keyed by filter. Each
`PastePalClipping` receives an atomically assigned runtime identifier on
initialization; it is stable for the object's lifetime, not persisted, and not
part of equality. The memory stores these identifiers as `NSNumber` values
instead of copying full text contents, and `PastePalBezelModel` maps an
identifier to the current filtered index (returning `NSNotFound` when the item
is no longer visible). Every selection update refreshes the memory for the
active filter; opening the bezel first tries the most recently selected item
across all filters, then the All filter's memory, then row 1. Searching does
not overwrite the filter memory: it is a temporary view, and only an explicit
paste records the searched item as the last selection.

The active filter itself is also remembered in memory (`lastBezelFilter`) and
restored the next time the bezel opens; it is not written to `NSUserDefaults`.
A separate `bezelHasPendingNewClipping` flag is set whenever a new copy is
accepted. On the next open, if the newest history item is visible under the
current filter, that filter stays and row 1 is selected; otherwise the filter
falls back to All and row 1 (the new item) is selected. The flag is then
cleared, so ordinary opens return to the remembered filter and selection.

### Event routing and focus latch

`BezelWindow sendEvent:` handles `flagsChanged` and list-mode key presses in one
place. `flagsChanged:` is deliberately not overridden: NSWindow would deliver
the same event through the responder chain after `sendEvent:`, and the
duplicate `metaKeysReleased` call used to paste twice. When the search field is
first responder, key events go to its field editor instead;
`control:textView:doCommandBySelector:` intercepts Up/Down, Page Up/Down,
Return, and Esc, but returns NO while `hasMarkedText` is true so input methods
keep composing. Left/Right stay with the field editor for cursor movement while
searching. Non-empty text changes are debounced for 120 ms so fast typing does
not rebuild results on every keystroke; text identical to the committed query
is skipped and clearing the field applies immediately. IME composition changes
(starting while `hasMarkedText` is true) cancel any pending debounce and are not
committed. Ending editing and the intercepted navigation, commit, and cancel
commands flush the pending query before acting; reset, close, and destruction
cancel it. `performKeyEquivalent:` only consumes Command-1 through Command-0
and Command-, so Command-A/C/V still work in the search field. Clicking a row,
the empty area, the filter control, or a preview button ends search editing and
returns keyboard focus to the list. The search field uses
`NSFocusRingTypeNone`, since the system ring clashes with the bezel background.

`PastePalBezelFocusState` protects the common hold-Shift-Command-V flow. When
the bezel is not sticky, pressing `/` or clicking the search field latches the
focus state before the modifier keys are released, which prevents the release
from immediately pasting. The latch resets only on paste or close; clearing the
search does not reset it. Sticky mode never pastes on modifier release.

### Favorites

Favorites are a `favorite` flag on `PastePalClipping`. `PastePalOperator`
exposes `toggleFavoriteAtIndex:`, which flips the flag on the current history
entry and refreshes the row; pressing `F` or the preview's Favorite/Unfavorite
button calls it. The ★ Favorites filter is therefore just another predicate in
`PastePalBezelModel` over the single history timeline. Unfavoriting does not
delete the entry immediately: it stays in history and is subject to the normal
`rememberNum`/capacity trimming from then on. The preview button title comes
from the current flag (`Favorite` when unflagged, `Unfavorite` when flagged).

## Localization

All user-visible strings added for the bezel and the language menu go through
`NSLocalizedString` / `NSLocalizedStringWithDefaultValue`, with English as the
default fallback. Resources:

- `English.lproj` and `zh-Hans.lproj`
- `Localizable.strings` — bezel, preferences, alerts, relative time
- `InfoPlist.strings` — Apple Events usage description
- `ShortcutRecorder.strings` — hotkey recorder labels and validation messages
- `MainMenu.xib` — menu bar, preferences tabs, and General/Hotkeys labels;
  object IDs and connections are identical between the two translations

The General tab's Language menu stores `preferredLanguage` (`system`,
`zh-Hans`, or `en`). On launch, before `NSApplicationMain`, `main.m` writes the
selected language to the app domain's `AppleLanguages` (or removes the override
for Follow System), so nib and strings resolution pick the right `.lproj`.
Changing the language prompts for a restart because bundles are resolved once at
launch. Date formatting uses `PastePalDisplayLocale()`, derived from the loaded
bundle localization, so dates follow the in-app language rather than the system
locale.

## Build and CI

`PastePal.xcodeproj` builds the app, helper, and test targets. The shared
`PastePal` scheme runs the test target. GitHub Actions uses `macos-latest` with
the latest stable Xcode to build and run tests on every pull request.

The release workflow builds an unsigned archive, copies the app out with
`ditto`, stamps the helper's version from the main app, and signs the helper and
app from the inside out with a Developer ID Application certificate, hardened
runtime, and a secure timestamp. It notarizes and staples the app, creates a DMG
with an Applications symlink, then signs, notarizes, and staples the DMG before
publishing it with its SHA-256 checksum for `v*` tags. Tag builds fail if the
signing or notarization credentials are missing; `workflow_dispatch` builds
without a certificate fall back to ad-hoc signing.
