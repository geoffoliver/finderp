# Stage 4: settings and System 7

Expands Stage 4 of [plan.md](plan.md), which stays the authority on behaviour.
Stage 4 is approved. Tests are written before the code they cover.

**Status: 4a is built, tested and tried by Geoff. 4b is built and tested, and
Geoff has seen it (2026-12-30): "it'll do ok", but the larger icons are "meh". They could be
redrawn later. Next is 4c.**

## Pieces

Each ends with a working app and is a good place to clear.

| | Piece | Proved by |
|---|---|---|
| 4a | Small settings: icon size, extensions, collapsing on double-click | `SettingsTests`, `FullNameTests`, then by hand |
| 4b | New icons for folders, network drives and the Trash | Pictures at each size for Geoff, then by hand |
| 4c | One window for all folders, with Back and Forward, as a setting | Window tests, then by hand |
| 4d | Calculated folder sizes in lists, as a setting | Tests on temporary folders and a slow loader |
| 4e | Small icon view, icon arrangement, Clean Up | Grid tests, then beside Mac OS 9 |
| 4f | Search (Cmd-F): Spotlight where indexed, and a name search elsewhere that can be stopped | Tests on temporary folders, then by hand |
| 4g | System 7 skin, switching live | Pixel tests against captures |

4g needs System 7 to measure from. Geoff is working on an emulator, or else screenshots
(2026-12-30). It is last so that nothing waits for them.

## 4a: small settings

- The start folder was already in Settings.
- **Icon size** (Views): Standard 32, Large 64, Extra Large 128. They are multiples of
  32 so that the skin's own icons stay crisp. The space around icons stays the same.
  It applies to every icon view. Lists keep 16-point icons.
- **Show all file name extensions** (General) is off at first, which leaves it to macOS.
  Finderp then shows a name as macOS gives it. `FileItem.fullName` adds the extension.
  Folders are left alone, because macOS translates names such as "Photos.localized".
- **Double-clicking a title bar collapses the window** (General) is on at first. The
  collapse box and the menu work either way.

## Tried by hand (4a)

Geoff tried all three settings on 2026-12-30, without saying which of these were covered:

- Each icon size, in both grid spacings: clicking, dragging, renaming, arrow keys, and
  a window's zoom box.
- Extensions on and off, in both views, with a file whose extension macOS hides.

## 4b: new icons

Chosen by Geoff, 2026-12-30. The numbers are in `~/Downloads/macos8-icons/System-Resources-32.png`,
which is outside the repository and for reference only.

| Icon | Original |
|---|---|
| Folder | -3999 |
| Network drive | -3972 |
| Trash, empty | -3993 |
| Trash, full | -3984 |

- Standard (32) and the 16-point ones in lists and title bars are pixel-sharp. Large and
  Extra Large are smoother drawings with more detail, not enlarged pixels.
- Drawn fresh in code in the same style, never traced or converted from Apple's pixels. No
  original goes into the repository, nor any scaled copy of one.
- Other icons stay as they are. The open folder and the alias arrow are drawn to fit the
  folder, so check them against the new one.
- Today every disk gets `drawDiskIcon`, servers included, so items and title bars must first
  know which disks are servers, without asking a server that may be lost.
- `drawTrashIcon` is used only in title bars and path menus. Showing full or empty needs a
  count of the Trash, which can need Full Disk Access. Without it, show the empty one.
- `drawFolderIcon` is one drawing for every size now. Show Geoff pictures at 16, 32, 64
  and 128 before connecting the new ones.

How it was built:

- `PlatinumIcon` draws the four icons and `IconBrush` paints them, sharp up to 32 points and
  smooth above. `build/icons.png` shows them all.
- `IconStore.drawn` makes each of the skin's icons at the size it is seen at.
- `FileItem.isServer` comes from the system's list of disks. A window knows its own server
  (`titleIconKind`), so neither asks a server anything.
- The Trash window judges full or empty by what it has read, apart from `.DS_Store`. Seen from
  a folder inside it, the Trash is always full. No separate count is needed.
- The pictures in `~/Downloads/macos8-icons/custom` are Apple's originals enlarged 16 times,
  pixel for pixel. Geoff said later that day that using the originals would be acceptable if
  needed. They exist only at 16 and 32, so our drawings were kept.

To try by hand (4b): each icon size, an open folder, an alias to a folder, a label on a
folder, a real server in the computer window and its own title bar, and the Trash window
before and after emptying.

Not explained: in full test runs `aNewFolderIsSelectedAndReadyToName` (list) failed twice,
with no name editor and nothing selected. The five full runs after that
passed, as did four of the previous commit. Once, `test.sh` also said a part
stopped early though every test was counted. Look closer if either comes back.

## Watch for in later pieces

- 4c: `AppDelegate.windows` is keyed by folder, and `FolderWindowController.folder` never
  changes. Renamed folders already swap a window for a new one (`follow`).
- 4d: never on servers without being asked, never on the main thread, and stopped when
  the window closes. A disk's Size already shows what it holds.

## Checking

`scripts/test.sh` runs everything (381 tests, about 30 seconds). Plain `swift test` uses the
wrong toolchain and fails to build.
