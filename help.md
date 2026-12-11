### PastePal Help

**Basics**

Copy the same way as always.

Paste the same way as always.

Press the main hotkey (Shift-Command-V by default) to open the clipboard
history bezel, or use the PastePal menu-bar icon.

**The Bezel**

The bezel is a translucent panel that appears in the middle of the screen and
shows up to ten clippings at a time. It opens at the newest clipping. Move the
selection with the Up and Down arrow keys (or `j` and `k`); the list scrolls
continuously and does not use pages.

If "sticky bezel" is enabled, you do not need to hold the Command key. Press
Return to paste the selected item and close the bezel, or Esc to close it
without pasting.

**Bezel keystrokes**

- **Down Arrow** or **j**: Move to the next (older) clipping.
- **Up Arrow** or **k**: Move to the previous (newer) clipping.
- **Page Down**: Move down one viewport.
- **Page Up**: Move up one viewport.
- **Home**: Jump to the newest clipping.
- **End**: Jump to the oldest clipping.
- **Return**: Paste the selected item and close the bezel.
- **Space**: Open or close the image preview for the selected clipping.
- **Esc**: Clear the search first; when the search is empty, close the bezel.
- **Command-1** through **Command-9**: Paste the corresponding visible row
  directly.
- **Command-0**: Paste the tenth visible row.
- **F** or **f**: Move the selected item to favorites and remove it from the
  current history. Under the Favorites filter, this is ignored.
- **Backspace** or **Delete**: Delete the selected item.
- **s** or **S**: Save the selected text clipping to a file. Capital **S**
  also deletes it from the history. Images cannot be saved this way.
- **/**: Focus the search field. The shortcut can be changed in
  Preferences > Bezel.
- **Command-,**: Open the PastePal preferences panel.

**Search and filters**

Type in the search field to filter the history as you type. Matching ignores
case and covers text contents, image descriptions, and source application
names. Matches are highlighted in yellow.

The filter control above the list switches between All, Text, Images, Links,
and ★ Favorites. The Favorites filter browses the separate favorites store;
closing the bezel returns to the history.

When a search has no results, the bezel shrinks and shows the active search
scope. Clearing the search restores the previous selection and scroll position.

**Images**

PastePal records clipboard images alongside text in the same history timeline.

- Supported clipboard formats: PNG, TIFF, JPEG, and HEIC.
- Images are shown as a two-column grid with thumbnails. Use the arrow keys
  and paging keys to move through the grid.
- Press Space to open the side preview. It shows the full image, dimensions,
  format, byte size, source application, and timestamp, with Paste, Favorite,
  and Delete buttons.
- Copying the same image again moves the existing entry to the top instead of
  creating a duplicate.
- Text and images share the history limit configured in Preferences
  ("Remember").
- Image files use a separate storage cap (500 MB by default, configurable in
  Preferences > General). The oldest non-favorite images are removed when the
  cap is exceeded.
- A single image larger than 50 MB is ignored.
- Favorites are never removed automatically.
- Choosing Clear removes both text and images from the current history and
  deletes image files that are no longer referenced.

**Menu features**

The PastePal menu lists recent clippings and lets you search them, clear the
current history, merge text clippings into one entry, switch to favorites, and
open the preferences panel. Option-click the menu-bar icon to pause or resume
clipboard tracking, for example while copying passwords.

**Preferences**

The preferences panel lets you change the hotkey, history size, bezel behavior,
image storage limit, launch-at-login, and other options. The Bezel tab also
controls long-text truncation, row density, source icons, auto-scrolling, and
the focus-search shortcut.

The General tab includes a Language menu with Follow System, 简体中文, and
English. Changing the language asks you to restart PastePal; the new language
applies to the menu, preferences, bezel, alerts, and date formatting after the
restart.
