# Stage 4: settings and System 7

Expands Stage 4 of [plan.md](plan.md), which stays the authority on behaviour.
Stage 4 is approved. Tests are written before the code they cover.

**Status: 4a is built, tested and tried by Geoff. 4b is built and tested, and
Geoff has seen it (2026-12-30): "it'll do ok", but the larger icons are "meh". They could be
redrawn later. 4c is built, tested and tried by Geoff.
4d is built, tested and tried by Geoff. 4e is built and tested, and Geoff
said it "looks great" (2026-12-30). 4f is built, tested and tried by
Geoff ("works great", 2026-12-30). 4g is built, tested and tried by
Geoff ("looks great", 2026-12-30), who chose to keep the strip above lists. Stage 4 is done.**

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

4g has System 7 to measure from: see "For 4g" below. Nothing is missing any more.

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
| Hard disk (added 2026-12-30, after 4d) | -3995 |
| Trash, empty | -3993 |
| Trash, full | -3984 |

- Standard (32) and the 16-point ones in lists and title bars are pixel-sharp. Large and
  Extra Large are smoother drawings with more detail, not enlarged pixels.
- Drawn fresh in code in the same style, never traced or converted from Apple's pixels. No
  original goes into the repository, nor any scaled copy of one.
- Other icons stay as they are. The open folder and the alias arrow are drawn to fit the
  folder, so check them against the new one.
- Every disk used to get `drawDiskIcon`, servers included, so items and title bars must first
  know which disks are servers, without asking a server that may be lost.
- `drawTrashIcon` is used only in title bars and path menus. Showing full or empty needs a
  count of the Trash, which can need Full Disk Access. Without it, show the empty one.
- `drawFolderIcon` is one drawing for every size now. Show Geoff pictures at 16, 32, 64
  and 128 before connecting the new ones.

How it was built:

- `PlatinumIcon` draws the icons and `IconBrush` paints them, sharp up to 32 points and
  smooth above.
- The hard disk and the network drive share one drawing of the drive (`drive`). It is used for
  every local disk, external ones and disk images included.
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
In 4f, `copyThenPasteIntoAnotherWindow` (icons) timed out once in a full run in the same way,
waiting for new items to be selected. It passed five times alone, and in the other full runs.

## 4c: one window, with Back and Forward

Settings > General > "Opening a folder: Uses the same window" (`Preferences.reusesWindow`),
off at first. Go > Back (Cmd-[) and Forward (Cmd-]), and two arrows at the right of the strip.

- A controller still belongs to one folder. To show another, `leaveWindow` gives up the
  window and a new controller takes it over (`takingOver`). Renamed folders use this too, so
  the window itself now stays.
- `FolderHistory` moves with the window. It follows renamed folders and forgets those that
  were trashed or ejected.
- If several folders are chosen quickly, the last wins (`turning`). Closing the window
  meanwhile opens nothing.

Choices made in 4c, easy to change:

- The strip's arrows are ours, because Mac OS 9 had none. They show while the setting is on,
  or while there is somewhere to go.
- The window stays where it is. The folder's view and sorting are its own, or the last
  folder's if it was never opened before. Its own window's place is kept until the window
  is moved or resized while showing it.
- A folder already open in another window comes forward there, even for Back.
- New Window, several folders at once, spring-loaded folders, and folders opened from other
  apps still get their own windows.
- Go menu places, Go to Folder and Connect to Server use the front window.
- Going up or back selects the folder just left.
- Ejecting the disk or trashing the folder being shown still closes the window.

Tried by hand (4c): Geoff did on 2026-12-30, and it "worked great". They were asked to try a
real server and Quick Look left open while changing folder, but did not list what they covered.

## 4d: folder sizes in lists

Settings > Views > "Calculate folder sizes" (`Preferences.calculatesFolderSizes`), off at first.

- `FolderSizer` measures two folders at a time in each window, each on its own thread.
  `FolderTree` tells it which folders are showing. Collapsing a folder or closing the window
  stops what is no longer needed.
- Only while the window is a list with its Size column showing. Until a size is known, "—".
- Apps and other packages get sizes too. Sorting by Size uses the sizes as they arrive.
- Never on servers. Get Info is how to ask there. Other disks and servers mounted inside a
  folder are left out without being looked at, and nothing is downloaded from iCloud.
- A folder is measured again when something inside it changes, but not within 10 seconds, or
  20 times as long as it last took. A home folder never stops changing.

Choices made in 4d, easy to change:

- Sizes are of the contents, as for files, not the space used on disk. A file with two names
  in the same folder counts once. Totals matched `find` exactly on three real folders, up to 1.4 GB.
- Parts that may not be read are left out of the total without saying so.

Geoff tried it on 2026-12-30 ("it works great"), without saying which of these were
covered: a home folder (without Full Disk Access, macOS may ask for permission
when measuring reaches protected folders), sorting by Size while sizes arrive, and a
window on a real server, which should show "—".

## Copy as Pathname

Asked for by Geoff, built and tried on 2026-12-30, after 4d. Holding Option turns Copy into
"Copy “Name” as Pathname" in the Edit menu and the menu for a right click (Option-Cmd-C).

- It copies plain text, one path to a line. With nothing selected, it copies the folder's own.
- macOS swaps the two items itself (`isAlternate`), which needs them side by side with the
  same key and only Option between them.
- The right-click menu for disks has no Copy, so it is only in the Edit menu for those.

## 4e: small icons, arrangement and Clean Up

View > as Small Icons, View > Arrange Icons, and View > Clean Up. The first two are
remembered for each folder.

- **Keep Arranged** (at first) is how icon views already worked: rows, in the folder's order.
- **Snap to Grid** lets icons be dragged about, one to a space.
- **Place Anywhere** lets them be dragged anywhere, and hides the grid mark in the strip.
  Clean Up then moves each to the nearest free space.
- `IconPlaces` holds the rules and `IconGrid` the geometry. Places are saved by file name in
  `iconPlaces`, measured in spaces of the grid, so they survive a change of icon size.
- `IconDesk` is shared by a window and its icon view. Renaming in Finderp keeps an icon's
  place, and its old name is forgotten once the folder has been read again.
- Moving icons never touches files. A drag that would do nothing to the files moves the
  icons (`orPlace`).
- AppKit keeps a collection view as wide as its window, so `IconCollectionView` sets its own
  width, for icons further to the right.

Choices made in 4e, easy to change:

- New icons take the first free space. Things dropped from elsewhere, and copies made by
  holding Option, land where they are dropped.
- Choosing a Sort command while icons are not kept arranged puts them in order once.
- Going back to Keep Arranged remembers the places for next time.
- Moving icons cannot be undone. Items renamed by other apps lose their places.
- Small icons are always 16 points, whatever the icon size setting. Large and small icons
  share their places.
- as Small Icons has no shortcut.

Small icons in wide spacing are measured from a Mac OS 9 capture Geoff took on 2026-12-30, and
`smallIconsAreSpacedAsInMacOS9` holds them to it: columns 192 apart, rows 24 (one gap of three
was 23), icons 4 from the top, and names 18 from the icon's left edge. How far the first column
is from the window's edge differs between captures, so that and the tight spacing are ours.

Geoff said 4e "looks great" on 2026-12-30, without saying which of these were covered: dragging one and several icons with a real mouse, which tests cannot do,
also while the window scrolls; a small nudge of a folder; Option-dragging; dragging in from
another window; each arrangement at each icon size; and reopening a window.

## 4f: Find

File > Find… (Cmd-F) opens an ordinary macOS window, like Connect to Server. It looks for
part of a name, starting from the front window's folder. Every word typed must be in the name,
in any order. Capitals and accents make no difference.

- `FileSearcher` asks Spotlight and reads the folders at the same time, on a thread each.
  Spotlight is quick but leaves things out and cannot say what: on 2026-12-30 it gave 205 of
  the 263 items named "app" in Applications. So the reading always finishes the job, and
  covers servers and disks that are not indexed.
- Both follow the same rules (`Walk`): not inside packages or hidden folders, not through
  links, not on disks mounted inside, and nothing is downloaded from iCloud. Show Hidden Files
  applies here too.
- `FolderSearch` holds the results, sorts them off the main thread, and stops at 10,000. Stop
  never waits, even for a server that has stopped answering.
- Results follow files that Finderp moves, renames or trashes.
- In results: Open (double-click or Return), Show in Folder (Cmd-Up), Get Info, Quick Look, Copy,
  Copy as Pathname, and dragging out.

Choices made in 4f, easy to change:

- Names only, not what is inside files. Spotlight could do that, but only where it has indexed.
- The search starts with Return or Find, not while typing.
- "All Local Disks" leaves out servers. To search one, start from a window on it.
- Move to Trash, Rename and labels are not offered on results. Show in Folder leads to them.
- The Where column cannot be sorted by.

Geoff tried it on 2026-12-30, without saying which of these were covered: a search of the home folder and of All Local Disks, Stop, a real server,
Show in Folder with one window for all folders on and off, Quick Look with the arrow keys, and
dragging a result into a folder window. Real Spotlight was only tried on `~/Work`,
`/Applications` and `/Library`; the tests use a pretend one.

## 4g: the System 7 skin

Settings > Appearance > "Windows look like" (the pane was called Fonts). Open windows change at once
and keep their size, selection and collapsed state. Each skin keeps its own fonts.

- `SystemSevenSkin` draws it, `SystemSevenIcon` its icons. `SystemSevenSkinTests` compares title bars,
  boxes, scroll bars, the strip, headings and triangles with the captures, point by point.
- The emulator brightened every colour, by raising each level to the power 0.7: EE became F3, and CCCCFF
  became DADAFF. The skin uses the original values, as Platinum does.
- `SkinMetrics` now says where the scroll arrows are, how long the box is, and where things go in lists.
  `boxes` says which title bar boxes there are.
- Geneva 9 has its original widths, and the original i, j, l and y, which the outline font draws
  differently (`PixelText.Original`). They come from about 60 lines of captured text. They suit
  the Geneva that macOS has and the one in `fonts/`, but not older ones named `GenevaPlain`,
  which the app does not pick.
- Two installed fonts can both be called Chicago. The one in `fonts/` has the original widths, so
  it is preferred. Title text has no grey edges in this skin.
- Scroll views now clip to their bounds. Without that, a list painted over the window's edge after a
  change of skin.

Choices made in 4g, easy to change:

- Lists keep the strip, with the headings below it. In System 7 the headings took the strip's place, but
  then the number of items, free space and the Back and Forward buttons would have nowhere to go.
- There is no collapse box, but double-clicking the title bar and the menu still collapse a window.
- There is no button to reverse a list's order. Clicking the sorted heading again does it, and as
  in System 7 nothing shows which way it runs.
- Aliases are marked only by their slanted names, as in System 7.
- The edges for resizing are only 2 points wide, like the frame. The grow box works as before.
- Icons are our own drawings. Icon spacing and the size choices are the same in both skins.
- The Back and Forward arrows and the network drive are ours, because System 7 had neither.

Geoff tried it on 2026-12-30, without saying which of these were covered: switching with several windows open, one of them collapsed; dragging the scroll box
and holding each arrow; pressing the close and zoom boxes; labels on icons and in lists; renaming;
and one window for all folders turned on.

## For 4g: the System 7 captures

Geoff took seven and a recording on 2026-12-30, from Infinite Mac in a browser. They are in `~/Downloads/macos7`,
outside the repository because they show Apple's artwork.

- The system is Mac OS 7.6. In the first six, every System 7 pixel is a clean block of two by two. The blocks start at
  (0, 1) in some pictures, (1, 1) in others.
- Colours are in the profile of Geoff's screen ("LG Ultra HD"). Convert them to sRGB first,
  and check that white, black and greys come out as expected.
- They show: active and inactive windows, title bars, the strip with its double line, icon
  view, scroll bars active, inactive and with nothing to scroll, folders that are plain, open,
  selected, and selected in an inactive window, disk icons, and the Trash empty and full.
- The seventh (8.44.36) shows a list: headings with the sorted one underlined, triangles both
  ways, indented rows, sizes and kinds. Its rows are 16 pixels apart, each level is indented
  24, and folders have a small plain icon. No darker column, no lines between rows.
- The recording shows the zoom box pressed at 2.57 to 3.37 and 4.85 to 5.28 seconds, and the
  close box at 6.90 to 7.35. Nothing happens after about 10 seconds.
- Pressed, both boxes look the same: 11 pixels square, a black edge, lilac inside, and a black
  star of eight rays with a clear centre. Counting from the edge at 0, the straight rays are at
  5, from 1 to 3 and from 7 to 9. The slanted ones are two pixels each: (2, 2) and (3, 3), and
  the same in the other corners.

```
###########
#    #    #
# #  #  # #
#  # # #  #
#         #
####   ####
#         #
#  # # #  #
# #  #  # #
#    #    #
###########
```

- A selected row in a list: only the icon and the name are selected, not the whole row, just
  as in Mac OS 9 (Geoff, 2026-12-30). Finderp's lists already do this.
- A pressed scroll arrow, from Geoff's second recording (10.02.58, also in `~/Downloads/macos7`):
  the arrow turns solid black, outline and inside, and keeps its shape. Its button does not
  change, unlike Platinum's. The up arrow is clearest at about 6.8 seconds, with the pointer clear
  of it. The down arrow is pressed at about 4.4 and 5.1. The recording also shows active scroll bars,
  with the box at several places, in a list longer than its window. Its colours are Rec. 709.
  macOS puts a narrow space before "PM" in these names, so match them with a wildcard.
- What differs from Platinum: no collapse box, the title bar has no icon, everything is flat
  white, and the scroll bar's box is one fixed size.

## Icons from picture files

Geoff asked on 2026-12-30 whether icons made in Photoshop could replace the drawn ones, and
made five for Platinum on 2027-01-01. They tried them in a preview, at every size, and said
it "looks great".

- `icons/README.md` lists them. `build-app.sh` puts 256 pixel copies in the app's Resources.
- `IconPictures` loads and scales them, and `IconStore.drawn` uses them where there are any.
  Everything else is still drawn: System 7, the computer, and the alias arrow.
- The open folder is the skin's dots in the outline of the folder's picture (`drawDots`).
- Tests and `swift run` have no pictures, so they use the drawings. The web page's pictures
  are made with the real ones.

## Checking

`scripts/test.sh` runs everything (509 tests, about 45 seconds). Plain `swift test` uses the
wrong toolchain and fails to build.
