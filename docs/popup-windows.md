# Pop-up windows

Expands "Pop-up windows" in Stage 5 of [plan.md](plan.md). Asked for by Geoff, who put it ahead of
Aqua on 2026-12-30. Tests are written before the code they cover.

**Status: Geoff settled the open questions on 2026-12-30. P1 is done, and Geoff said it
"looks awesome". P2 is done; Geoff tried it and said it "looks awesome". P3 is done
(578 tests); Geoff tried it and said it "looks great". Pop-up windows are finished.**

## What the recording shows

Geoff's recording of Mac OS 9 in SheepShaver, 25 seconds, exactly 2 pixels per point. It is in
`~/Downloads/macos8` and stays outside the repository (other windows show around its edges).
Times are seconds into it.

- **View menu (5 to 7):** "as Window" and "as Pop-up Window" are a pair of their own, one ticked.
- **Turning into one by menu (7.5):** outlines run from the window down to the bottom of the screen, and
  the pop-up window appears there, open, at the left edge, with the size it had.
- **Clicking the tab (10):** closes it at once to the tab. The window behind does not become active.
- **Clicking the tab again (16):** opens it at once, above the same tab.
- **Dragging the closed tab sideways (13 to 15):** an outline of the tab follows, and the tab moves on release.
- **Dragging the tab up (17):** the outline has the tab's shape at first, then becomes a plain window
  outline. On release it is an ordinary window there.
- **Dragging a window down (19 to 21):** the outline stays plain until its top is about a title bar's
  height from the bottom, then takes the tab's shape. On release it becomes a *closed* tab, and
  the next window becomes active.
- **Dragging a closed tab up (22 to 24):** makes an ordinary window of the full size.

Not in it: dragging files over a tab, resizing, and opening an item from inside. Two later recordings show more.

### Second recording (11.19.17 PM, 48 seconds)

- **Clicking elsewhere (43 to 47):** an open pop-up window closes to its tab at once, whether the click is on another
  window (which becomes active) or on the desktop (nothing does). So in the Finder an open one is never inactive.
- **Dragging a file onto the closed tab (18):** it opens within about a third of a second, much sooner than a folder
  springs. The tab's folder icon darkens and the contents get the usual blue drop border. After the drop (20) it
  closes at once, before the copy window appears.
- **Right grip (24 to 27, and 38):** changes width and height together. The left edge, the bottom and the tab stay put.
  The outline has the tab's shape, with lines for the strip, grips and scroll bars. The size changes on release.
- **Dragging an open window by its tab (28 to 32):** the outline has the tab's shape for the first few points, then is a
  plain window that follows the pointer both ways. Back at the bottom only the tab's outline shows, and
  letting go there leaves a *closed* tab at the new place.
- **Pulling a closed tab up part of the way (32 to 34):** the outline has the tab's shape, with the window's body below
  it running off the screen. On release the window is open at that height, with its lower part, scroll arrows included,
  below the edge of the screen. The size is not changed: closed and opened again, it has its full height.
- **Dragging the tab of a window pulled up like that (35):** a few points up moved it up a few points. The outline
  did not follow the pointer sideways.
- **Where the tab is along the window (24 to 35):** it need not be at the left end. This one was about 70 points along,
  and kept that place through resizing, moving and closing.
- **Dragging a window down (15):** as in the first recording. The tab's shape appears with the pointer
  roughly 15 points from the bottom.

### Third recording (11.20.54 PM, 10 seconds)

- A file is dragged onto the closed tab, which opens (2), then held over a folder inside (2.5 to 4). The folder darkens.
- After about a second and a half the pop-up window closes to its tab, and the folder opens as an *ordinary* window, with
  outlines growing from its icon, centred on the pointer, in front of the tab.
- The drop goes into that window, which stays open afterwards.

Still not seen: the left grip, a double-click on an item inside, and the drag leaving an opened pop-up without a drop.

## Looks (Mac OS 9)

Measured in points; the recording is compressed, so colours are matched to the ones Platinum already uses.

- The tab is 19 high, and starts 2 to the right of the window's left edge. Its top corners are
  cut by a point. The icon starts 7 in, the title 26 in, and the tab ends 15 after the title.
- There are no close, zoom or collapse boxes.
- Below the tab the frame has a top edge 6 thick, then the strip. The sides are 4 thick (`00 FF AA 00` on the
  left, `00 EE 99 00` on the right), thinner than an ordinary window's 6. The shadow is grey (44).
- A closed tab always looks active. An open one closes when another window is
  clicked, so there is no inactive look to copy; ours, for when another app is in front, is our own.
- The strip has a grip of diagonal lines in each top corner, 12 by 12, for resizing. The grid mark moves
  right to make room.
- The bottom has no frame: the scroll bar touches the edge of the screen. The grow box is blank.

System 7 had no pop-up windows, so its tab will be our own, in that skin's black, white and grey.

## Behaviour beyond the recording

From memory of Mac OS 8 and 9, to check with Geoff by trying it:

- A tab opened by dragging files over it closes again when the drag leaves. (That it opens, and closes after the drop,
  is recorded.) Dropping on the closed tab puts them in the folder.
- Opening an item from a pop-up window by double-click closes it to its tab. (Recorded for a folder that springs open.)
- The left grip mirrors the right one, which is recorded.

Ours:

- Whether a folder is a pop-up window, where, and whether it is open are remembered with its view.
- Tabs and ordinary windows that were there when Finderp quit come back when it starts.
- A tab dropped on another slides to the nearest free place, if there is one.
- Command-W on a pop-up window closes it to the tab. "as Window" or dragging it up makes it ordinary again.
- With one window for all folders, a pop-up window keeps its folder, and folders opened from it use the ordinary window.
- Changing screens moves the tabs to the new bottom edge.

## Pieces

1. **P1, the shape:** drawing the tab, frame and grips in both skins, with pixel tests. View > as Window and as
   Pop-up Window. Clicking the tab. Remembering it.
2. **P2, dragging:** first, closing to the tab when another Finderp window is clicked. Then the tab sideways and up, a window down to the bottom, with outlines, pulling a
   closed tab part of the way up, and resizing by the grips.
3. **P3, files:** springing open during a drag (fast for a tab, and closing when a folder inside springs), dropping on a tab, closing after opening an item, and tabs
   coming back at start.

Each piece ends with the web page brought up to date, and Geoff trying it.

## How it fits

- `ClassicWindow` gains a third state beside open and collapsed. The geometry (bottom edge, free places, when a
  drag changes shape) goes in `WindowGeometry`, where it can be tested without windows.
- Title bars are dragged with `performDrag`, where macOS moves the window and tells us little. Dragging down to
  the bottom needs our own drag loop near there, or the end position checked on release. Try the second first,
  because it keeps macOS's own behaviour everywhere else.
- `FolderViewState` gains an optional field, so files saved by earlier versions still load.

## P1, as built

- `ClassicWindow.popUp` is the place of a pop-up window, or nil. `isShaded` is true when only the tab shows, so
  everything that already held back in collapsed windows holds back here too.
- `WindowGeometry.popUp` puts it on the screen's true bottom edge. Near the right of the screen the window
  slides left behind its tab, which stays put. `freeTabX` gives a new one the first free place from the left.
- `FolderViewState.popUp` is saved beside the ordinary frame, so "as Window" goes back to where it was.
- The recording mixes a quarter of each neighbouring pixel into every pixel. Undoing that gave exact values, which
  `PopUpSkinTests` holds the drawing to.
- Zoom, Minimize, Back and Forward are off in pop-up windows. Collapse Window opens and closes the tab.
- A double-click on a tab counts as one click.

To try by hand (P1): View > as Pop-up Window and back; clicking the tab; several tabs side by side; Command-W;
closing Finderp and opening the folder again; both skins; a tab behind the Dock. Dragging and resizing are P2.

## P2, as built

- `PopUpDrag` in `WindowGeometry.swift` says what letting go would leave: a closed tab, a window raised part of the
  way, or an ordinary window. Once it has been an ordinary window it stays one until it is back at the bottom.
- `ClassicWindow.pressTab` drags the tab and `dragGrip` resizes, each with an `OutlineWindow` (also used by `ZoomRects`).
- An ordinary window is still moved by macOS. `followTitleDrag` only watches the pointer, and near the bottom hides the
  window and shows the tab's outline. The recording shows an outline all the way; ours moves the real window.
- `PopUpPlace.tabOffset` is how far along the window the tab is. Files saved by P1 load without it.
- How far a window was pulled up is not saved, and closing the tab forgets it.
- Closing when another window is chosen listens for `NSWindow.didBecomeMainNotification`, so it covers Settings and Find
  too. Clicking the Mac's desktop makes Apple's Finder active, so like any other app it leaves the window open, in grey.
- Clicking the tab of an open one that is not active only makes it active (Geoff, 2026-12-30). `wasActive(before:)` compares
  times, because macOS can make the window active before it hands over the click.
- "as Window" after dragging a window down goes back to where the drag began.
- The left grip moves the left edge, and the tab only once the edge reaches it. Our guess, as it was not recorded.

### To try by hand (P2)

Tests use pretend mouse events. Geoff tried this on 2026-12-30 and liked it, without going through the list:

1. Drag a window by its title bar to the bottom: the tab's outline, letting go there, and pulling back up instead.
   Also a collapsed window, and one dragged down quickly.
2. Drag a closed tab along, onto another tab, part of the way up, and all the way up.
3. Drag an open one by its tab: up, and back down. Sideways alone does nothing, as in the recording.
4. Both grips, also on a window pulled part of the way up, and near the right of the screen.
5. Click another Finderp window while one is open; choose an ordinary window from the Window menu.
6. With a second screen, drag a tab across.

## P3, as built

- `ClassicFrameView` takes drags only while its window is a pop-up window, and only over the tab. It hands them to the
  folder's `DropHandler` (`updatedOverTab`), so what can be dropped is decided in the same place as in the window.
- The tab opens after 0.3 seconds, or the setting's delay if that is shorter. With spring-loaded folders turned off
  it stays closed, but still takes drops.
- `SpringFolders` keeps tabs in the same list as folders that sprang open. A tab closes when it takes a drop, when the drag ends,
  or half a second after the pointer leaves the window. Going to another tab closes everything that sprang open.
- One opened by hand stays open after a drop.
- A folder that springs open inside closes the pop-up window once its own is on the way. That also goes for one opened
  by hand, as in the double-click. A folder whose own window is a closed tab opens that tab instead.
- Opening items by double-click, menu or keyboard closes the pop-up window. Open With does not.
- `Preferences.openFolders` lists the folders with windows, from the back, and `AppDelegate.restoreWindows` brings them back, tabs
  closed. Ordinary windows come back too (Geoff noticed that they did not, 2026-12-31). A new window opens only if no ordinary
  one comes back. macOS closes every window of an app that quits, so `applicationWillTerminate` freezes the list first; without
  that, tabs were lost. A folder that cannot be found at the start is dropped from the list.
- During a drag the icon in the tab darkens. System 7's tab has no icon, so all of it turns black, which is our own.

### To try by hand (P3)

AppKit's own dragging cannot run in tests, so these matter:

1. Drag a file onto a closed tab and let go at once. Then hold it there until the tab opens, and drop it inside.
2. Hold it over a tab, then leave without dropping.
3. Through a tab into a folder inside, and drop it in the window that opens.
4. From one tab to another. Also from Apple's Finder, and with a tab the Dock covers.
5. Double-click a folder and a document in a pop-up window.
6. Quit with two or more tabs and two or more windows, and start again.
7. Tiling (not a pop-up window): drag an ordinary window to the left, right and top of the screen, and away again; the
   same from Window > Move & Resize; then click the outer corners of its boxes.

## Decided by Geoff (2026-12-30)

0. **Losing focus:** Mac OS 9 closed them as soon as they were not in front. Geoff prefers ours, which stay open in grey behind
   other apps, as a bigger place to drag to.
1. **The Dock:** tabs sit at the true bottom of the screen, even where the Dock covers them. Geoff wants
   that freedom.
2. **Other apps:** tabs go behind with the rest of Finderp's windows, as in Mac OS 9 (Geoff checked in SheepShaver).
