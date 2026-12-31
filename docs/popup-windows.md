# Pop-up windows

Expands "Pop-up windows" in Stage 5 of [plan.md](plan.md). Asked for by Geoff, who put it ahead of
Aqua on 2026-12-30. Tests are written before the code they cover.

**Status: Geoff settled the open questions on 2026-12-30. P1 is built and tested (530 tests),
and Geoff said it "looks awesome". P2 is next.**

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

Not in it: dragging files over a tab, resizing, and opening an item from inside.

## Looks (Mac OS 9)

Measured in points; the recording is compressed, so colours are matched to the ones Platinum already uses.

- The tab is 19 high, and starts 2 to the right of the window's left edge. Its top corners are
  cut by a point. The icon starts 7 in, the title 26 in, and the tab ends 15 after the title.
- There are no close, zoom or collapse boxes.
- Below the tab the frame has a top edge 6 thick, then the strip. The sides are 4 thick (`00 FF AA 00` on the
  left, `00 EE 99 00` on the right), thinner than an ordinary window's 6. The shadow is grey (44).
- A closed tab always looks active. How an open but inactive one looks was not recorded; ours follows
  ordinary inactive windows.
- The strip has a grip of diagonal lines in each top corner, 12 by 12, for resizing. The grid mark moves
  right to make room.
- The bottom has no frame: the scroll bar touches the edge of the screen. The grow box is blank.

System 7 had no pop-up windows, so its tab will be our own, in that skin's black, white and grey.

## Behaviour beyond the recording

From memory of Mac OS 8 and 9, to check with Geoff by trying it:

- Dragging files over a closed tab opens it after the spring delay, and it closes again when the
  drag leaves or ends. Dropping on the closed tab puts them in the folder.
- Opening an item from a pop-up window closes it to its tab.
- The grips resize from the top corners. The bottom stays where it is.

Ours:

- Whether a folder is a pop-up window, where, and whether it is open are remembered with its view.
- Closed tabs that were there when Finderp quit come back when it starts. Ordinary windows do not, as now.
- A tab dropped on another slides to the nearest free place, if there is one.
- Command-W on a pop-up window closes it to the tab. "as Window" or dragging it up makes it ordinary again.
- With one window for all folders, a pop-up window keeps its folder, and folders opened from it use the ordinary window.
- Changing screens moves the tabs to the new bottom edge.

## Pieces

1. **P1, the shape:** drawing the tab, frame and grips in both skins, with pixel tests. View > as Window and as
   Pop-up Window. Clicking the tab. Remembering it.
2. **P2, dragging:** the tab sideways and up, a window down to the bottom, with outlines, and resizing by the grips.
3. **P3, files:** springing open during a drag, dropping on a tab, closing after opening an item, and tabs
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

## Decided by Geoff (2026-12-30)

1. **The Dock:** tabs sit at the true bottom of the screen, even where the Dock covers them. Geoff wants
   that freedom.
2. **Other apps:** tabs go behind with the rest of Finderp's windows, as in Mac OS 9 (Geoff checked in SheepShaver).
