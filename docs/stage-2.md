# Stage 2: managing files

Expands Stage 2 of [plan.md](plan.md), which stays the authority on behaviour.
Stage 2 is approved. Tests are written before the code they cover.

**Status: Stage 2 is done. All of it, 2a to 2e, is built, tested and tried by hand
(2026-12-30).**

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

- **Copy** is in the menu for one or several items (added at Geoff's request).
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
  window cancels it. So does starting a drag
  (`dragBegan`).
- AppKit's mouse tracking ends the tests' run loop, so tests replace it through
  `track` in the two views.
- Undo goes to `ClassicWindow` first, which gives it to text being edited, or
  otherwise to the files.

Choices made in 2b, easy to change:

- New Folder always goes in the window's own folder, even in an expanded list.
- Renaming shows the whole name, including a hidden extension, and selects the
  part before the extension. An empty name leaves the old one.
- File commands are off in a collapsed window, where the selection is unseen.
- Cut is for text only. For files, Move Here takes its place.
- Go to Folder looks for paths without "/" or "~" in the front window's folder.
- An undo that fails is dropped from the list, after an explanation.

## How transfers work (2c)

- `FileJob` is one running operation. After a second (`progressDelay`) it appears
  in the one Progress window, which never takes the keyboard. Stop keeps what is
  finished, and that can be undone.
- Undo and Redo are off while an operation is too new to be shown, because it
  could finish and be what Undo means. Once it is shown, Undo works on what was
  done before it. Undoing itself always takes turns.
- `ConflictWindowController` holds up only its own operation. Return means Keep
  Both and Escape means Stop, so no key replaces anything.
- Quitting during a copy, move, duplicate, delete or undo asks first, then stops it.
- `DropRule` decides between moving and copying by path alone, using the system's
  list of disks, so a drag never waits for a server. `DropHandler` applies it for
  both views. Files from an app that does not offer "move" are copied, not moved.
- Promised files (Mail, Photos, browsers) arrive in a temporary folder and are
  copied from there, so conflicts and Undo work as usual.
- `SpringFolders` closes windows that opened by themselves when the drag ends,
  except the one that took the drop. It watches the mouse button, because a drag
  from another app does not always say when it ends.
- New items are selected only if nothing else has been selected meanwhile.
- Tests use a pasteboard of their own (`FileCommands.pasteboard`), never the real
  one. AppKit's drag loop, and `performClick`, would end the tests' run loop.

Choices made in 2c, easy to change:

- Progress and conflict windows look like ordinary macOS. Geoff is happy with that.
- In a list, only an item's icon and name can be dragged or dropped on. Dragging
  from elsewhere in a row selects rows. Geoff agreed.
- Dropping on a package, an application or an alias counts as dropping in the window.

## Tried by hand (2c)

Geoff tried these on 2026-12-30, and all worked: dragging in both views, to and
from Apple's Finder, to the Trash in the Dock, from Mail, Photos or Safari, nested
spring-loaded folders, and a large copy with Stop, Undo and quitting. The dragged
icons were too far from the pointer, because AppKit drags whole cells. `trim` in
both views now leaves only the icon and name; Geoff has yet to try that.

## How looking at items works (2d)

- **Labels** are the Mac's tags. `TagStore` edits them where macOS keeps them,
  because Apple's own call takes the colour from custom tags and labels a link's
  original instead of the link. It also keeps the older single label in step.
- Setting a label is a `FileOperation` like any other, so it can be undone.
- `drawIcon(tint:)` colours icons as Mac OS 9 did. Most of the icon's own colour
  goes first, or a yellow label would turn blue folders green.
- **Open With** looks for applications each time its menu opens, off the main
  thread. For several items it offers only what can open them all.
- **Quick Look** is Apple's panel. The front folder window controls it, so it
  follows the selection, and arrow keys choose other items while it is open.
- **Get Info** is Apple's own window, at Geoff's request. Finder offers it to
  other apps as the service "Finder/Show Info", which needs no permission. It
  brings Finder forward, and the call waits for Finder to answer.

Choices made in 2d, easy to change:

- Choosing a label adds it, and choosing it again removes it, as in today's
  Finder. An item with several shows the colour added last.
- None removes every tag with a colour, and keeps tags without one.
- With nothing selected, Get Info is about the window's own folder.
- Space within a second of typing a letter is part of the name being typed.
- Open With does not change which application is the default.

## Tried by hand (2d)

Geoff tried 2d on 2026-12-30, and it all worked. Get Info was then changed from a
window of ours to Apple's, and Geoff confirmed that it works in the app.

## How the Trash works (2e)

Geoff chose both of these on 2026-12-30: the window is Finderp's own, and Apple's
Finder does the emptying.

- `TrashPlace` says where the Trash is. Its window (Go > Trash) shows the Trash of
  every local disk as one. A disk whose Trash cannot be read is left out.
- Reading it needs Full Disk Access. Without it the window explains, with a button
  to the right settings, and Empty Trash still works.
- Empty Trash asks first, with the number of items, then sends Finder its "empty"
  command (`TrashEmptier`). macOS asks once whether Finderp may control Finder.
- `FileCommands` cannot empty anything unless it is given `TrashEmptier.finder`,
  and only `FileCommands.shared` is. So no test can empty the real Trash.
- It is off while files are being changed, and Undo is off while it runs. After it,
  undos that needed something from the Trash are forgotten.
- Dropping on the Trash window, or a folder in it, is Move to Trash, with Undo.
- Two disks can have items of one name in the Trash, so `FolderTree` tells those
  apart by the folder they are in.

Choices made in 2e, easy to change:

- Items in the Trash can be opened, looked at, copied and dragged out. Renaming,
  labels, Duplicate, New Folder and Paste are off there.
- There is no Put Back, because Finder does not offer it to other apps.
- Servers' Trash is not shown or counted, because a lost server would hold up the
  window. If only a server has something in its Trash, Finderp says it is empty.
- Other disks' Trash is read again when the window comes forward or Finderp changes
  something, not watched.

## Tried by hand (2e)

Geoff tried these on 2026-12-30, and all worked: the Full Disk Access instructions,
dragging in and out of the Trash window with Undo, and emptying the real Trash.
macOS asked for permission to control Finder, and then the Trash was emptied.
Geoff mentioned no second question from Finder.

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

- Go to Folder can select a hidden file only while hidden files are shown.
- Replacing a folder reports it as gone, so its window closes.
- Some servers refuse extended attributes. Copies to them may fail (Stage 3).

## Checking

`scripts/test.sh` runs everything (308 tests, about 20 seconds). It builds once,
then runs separate parts at the same time. A new file with many window tests can
be added to its list; until then its tests run in "rest". The engine's
tests touch only their own temporary folders and small disk images, which they
mount inside those folders. On 2026-12-30, six safety rules were broken on purpose
in scratch copies (never overwrite, unchanged original, disks inside folders,
putting back a replaced item, removing partial copies, replacing an enclosing
folder). A test caught each one. The same was done
for eight rules in 2c, five about labels in 2d, and 17 about the Trash in 2e.

Tests must name their own pasteboards (`newPasteboard`). AppKit's
`withUniqueName` can give two test processes the same one.

Not tested: real servers (Stage 3), and disks formatted for Windows.
