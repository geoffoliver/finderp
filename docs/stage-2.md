# Stage 2: managing files

Expands Stage 2 of [plan.md](plan.md), which stays the authority on behaviour.
Stage 2 is approved. Tests are written before the code they cover.

**Status: 2a and 2b are done, tested and tried by hand (2026-12-30). Next is 2c.**

## Pieces

Each ends with a working app and is a good place to clear.

| | Piece | Proved by |
|---|---|---|
| 2a | The engine: every file change, conflicts, cancelling, undo | `FileOperationTests`, `FileOperationDiskTests`, `FileNamesTests` |
| 2b | New Folder, rename in place, Duplicate, Make Alias, Move to Trash, Undo and Redo, right-click menus | Window tests, then by hand on a scratch folder |
| 2c | Progress and conflict windows, then copy/paste, drag and drop, spring-loaded folders and their settings | The same, and with Apple's Finder and other apps |
| 2d | Open With, Quick Look, Get Info, labels | The same |
| 2e | Trash window and Empty Trash | Tests with a pretend Trash, then by hand |

## Right-click menus

All approved by Geoff, 2026-12-30. One item and empty space are in plan.md. Also:

- **Several items:** the item menu without Rename.
- **A disk:** Open, Get Info. Eject joins it in Stage 3. No Rename, Duplicate or
  Trash.

A command appears in the menus only once it works.

## Keyboard shortcuts

Geoff wants them (2026-12-30). They are the ones today's Finder uses, not Mac OS
9's, and each arrives with its command and shows beside it in the menu bar.

| Piece | Shortcuts |
|---|---|
| 2b | Shift-Cmd-N New Folder, Return Rename, Cmd-D Duplicate, Ctrl-Cmd-A Make Alias, Cmd-Delete Move to Trash, Cmd-Z Undo, Shift-Cmd-Z Redo, Shift-Cmd-G Go to Folder |
| 2c | Cmd-C Copy, Cmd-V Paste, Option-Cmd-V Move Here |
| 2d | Cmd-I Get Info, Space and Cmd-Y Quick Look |
| 2e | Shift-Cmd-Delete Empty Trash |
| Stage 3 | Cmd-E Eject, Cmd-K Connect to Server |
| Stage 4 | Cmd-F Find |

Go to Folder (Geoff, 2026-12-30) is in the Go menu. It asks for a path, accepts
"~", and opens that folder. If the path is a file, it opens the enclosing folder
with the file selected. If nothing is there, it says so and keeps what was typed.
The path is checked off the main thread, because it could be on a server.

While a name is being edited, Cmd-Z, Cmd-C, Cmd-V, Cmd-Delete, Return and Space
belong to the text, not the files. `FileCommandTests` checks this.

## How the engine works

`FileOperationQueue.run(operation, ...)` does one `FileOperation` off the main
thread and returns a `FileOperationResult`. Cancelling the Swift task cancels it.

- Operations run side by side, so renaming a file never waits for a long copy.
  They cannot overwrite each other, because nothing takes a name already in use.
- A copy is written under a hidden name (`.finderp-<id>`) in the destination and
  takes its real name only when complete. A crash can leave one of these behind.
- Each item succeeds or fails whole. One failure does not stop the others.
- Replace moves the old item to the Trash only when the new one is ready, and
  puts it back if the last step fails. `FileConflict.hasTrash` is false when
  Replace would be permanent, so the window can say so.
- Items on a disk with no Trash come back in `withoutTrash`, untouched. The app
  must ask, then run `.deletePermanently`.
- Moving to another disk checks every file's size, and that the original did not
  change meanwhile, before removing the original.
- Disks, and folders with a disk mounted inside, are never moved or deleted.
- Every change records its reverse. Undoing is itself an operation that can be
  undone, which is Redo. Undoing a copy moves the copy to the Trash.

## How the commands work (2b)

- `FileCommands` is shared by every window. It runs the engine, explains
  failures, asks before deleting for good, and keeps the undo and redo lists.
  Its `tell` and `confirm` are replaced in tests.
- After each operation it posts `.filesDidChange`. Windows read the changed
  folders again at once, because servers may not report changes. Windows on a
  renamed folder follow it, windows on a trashed one close, and saved window
  places and expanded folders follow too.
- `FolderWindowController.select(_:thenRename:)` waits for new items to be read,
  then selects them. Choosing something else meanwhile cancels it.
- `Renamer` and `NameEditor` edit names in both views.
- Clicking the name of the only selected item starts renaming after the system's
  double-click time. Any other click, key, drag, selection change or change of
  window cancels it. **2c:** starting a drag must cancel it too
  (`Renamer.cancelClick`).
- AppKit's mouse tracking ends the tests' run loop, so tests replace it through
  `track` in the two views.
- Undo goes to `ClassicWindow` first, which gives it to text being edited, or
  otherwise to the files.

Choices made in 2b, easy to change:

- Undo is unavailable while any operation is running. **2c must revisit this**,
  or a long copy will block Undo.
- New Folder always goes in the window's own folder, even in an expanded list.
- Renaming shows the whole name, including a hidden extension, and selects the
  part before the extension. An empty name leaves the old one.
- File commands are off in a collapsed window, where the selection is unseen.
- Cut, Copy and Paste are in the Edit menu for text only, until 2c.
- Go to Folder looks for paths without "/" or "~" in the front window's folder.
- An undo that fails is dropped from the list, after an explanation.

## Hidden files

Asked for by Geoff, 2026-12-30. View > Show Hidden Files, or Shift-Cmd-period,
applies to every window and is remembered (`Preferences.showsHiddenFiles`).
Hidden items have paler icons. In Applications, the hidden link to Safari stays
out of sight, because the real Safari is already listed. Hiding them again
forgets which hidden folders were expanded.

## Tried by hand

Geoff tried these in the running app on 2026-12-30, and all worked: Move to Trash
then Undo, the shortcuts (also while renaming), right-click menus, and renaming
long names and near window edges. Clicking a name to rename was added afterwards.

## Decisions made while expanding

- Duplicate and Keep Both both give "Name copy", then "Name copy 2". Pasting into
  the same folder does the same.
- Aliases are named "Name alias", new folders "untitled folder".
- Replacing a folder replaces all of it. There is no merging.
- If a folder and something inside it are both selected, the folder is enough.
- A name typed with "/" is stored as ":", as macOS does. ":" is refused, and so
  is a dot at the start, which would hide the item.

## Watch for in later pieces

- Duplicating something large shows no progress and cannot be stopped until 2c.
- Go to Folder can select a hidden file only while hidden files are shown.
- Replacing a folder (2c) reports it as gone, so its window closes.
- Some servers refuse extended attributes. Copies to them may fail (Stage 3).

## Checking

`scripts/test.sh` runs everything (219 tests, about 35 seconds). The engine's
tests touch only their own temporary folders and small disk images, which they
mount inside those folders. On 2026-12-30, six safety rules were broken on purpose
in scratch copies (never overwrite, unchanged original, disks inside folders,
putting back a replaced item, removing partial copies, replacing an enclosing
folder). A test caught each one.

Not tested: real servers (Stage 3), and disks formatted for Windows.
