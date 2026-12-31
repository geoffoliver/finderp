# Stage 1b: folder expansion and the list view's look

Status: **done. Geoff tried it on 2026-12-30.** Next is [stage-2.md](stage-2.md).

## How it works

- `FolderTree` (core) holds which folders are expanded and one `FolderModel` for
  each that is showing. `ListViewController` makes an `NSOutlineView` match it.
- What you expand loads at once. Restored folders, refreshes and Option-expanding
  load four at a time, so they cannot flood a server. Collapsing cancels.
- One `FolderWatcher` covers a whole window, because macOS limits how many there
  can be. A disk or share inside the list gets its own.
- Option-expanding stops at 2,000 expanded folders in a window, with a beep.
- Collapsing a folder remembers what was expanded inside. Option-collapsing forgets.
- An expanded folder is forgotten only when its parent was read successfully
  without it, so a lost server does not lose the places.
- `OpenFolders` knows which folders have windows, for the dotted icon.

## Matched to `reference/list-expanded.png` (Geoff, 2026-12-29)

Triangles stay in line at the left at every depth. Each level moves the icon and
name 24 points. Only the selected icon and name are marked, not the row. The item
count includes what is showing inside expanded folders.

## Still guessed

Each needs one screenshot, taken the same way:

- A list sorted the other way (click the button above the scroll bar)
- A list window behind another one, for its inactive headings
- A collapsed (windowshaded) window
- A scroll arrow and the sort button while held down (hard to catch; optional)
- Any name with a "j" in it. Ours touches the next letter, as in "Projects"

## The computer

- The title menu, Enclosing Folder and Go > Computer lead to a window named after
  the Mac (`FolderPath.computer`, really `/Volumes`). It lists the startup disk
  and every other disk and server that macOS shows. Mac OS 9 has no such thing.
- Still for Stage 3: ejecting, free space for each disk, and a server that has
  stopped answering, which would keep the whole list loading.

## Bugs Geoff found on 2026-12-29, fixed with tests

- Scroll bar arrows, track and knob ignored the mouse: `enclosingScrollView` is
  nil for a scroll bar. Pieces of the knob were left behind: AppKit redrew only
  where its own knob would be.
- macOS's resize zones covered the outer top corners of the close and windowshade
  boxes. The window now leaves out `.resizable` and resizes from its own left,
  right and bottom edges. The top edge does not resize.

## To check by hand

- Scrolling with the arrows, track and knob; the box corners; edge resizing and
  its cursors
- Any window manager, since `.resizable` is gone. macOS's own tiling moved windows without
  resizing them (found by Geoff, 2026-12-30). `ClassicWindow.allowTiling` now puts `.resizable`
  back during a title drag or a Window menu command, and for a second after
- Expanding folders on a real server
- The path menu and the closing animation

## Measuring from a screenshot

SheepShaver shows each Mac OS 9 pixel as 2 by 2 blurred ones. In
`docs/reference`, `sharp.swift IN OUT` undoes that, giving one pixel each. Then
`px.swift dump IMG X Y W H 1` prints colours, and `px.swift crop IMG X Y W H
SCALE OUT 1` magnifies. Compile with `swiftc -O` into a scratch folder.
Put measured rows into `PlatinumSkinTests` as expected values.

## Checking

`FINDERP_SNAPSHOTS=<folder> scripts/test.sh` runs the tests (130 pass) and saves
pictures of windows. `scripts/build-app.sh` builds the app. Mouse tests use
`ScriptedWindow`, because AppKit's own tracking silently ends the test run.
Capture only Finderp's or SheepShaver's window (`screencapture -l<window id>`).
