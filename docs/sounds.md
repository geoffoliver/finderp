# Sounds from Xounds

**Status: the shading sounds are built and tested on 2027-01-01, and Geoff tried them
that day ("worked great"). The title bar boxes and scroll bars come next.**

Finderp ships no sounds. It helps [Xounds Redux](https://totallynotmalicious.com) notice what its
windows do, and Xounds plays whatever sounds its user has chosen.

## What works already

Moving, resizing and closing windows already made sounds (Geoff, 2027-01-01).

## Shading

Xounds listens to accessibility, which has no word for a window collapsing. But it also takes a
message from WindowShade Redux, by the same developer. `ShadeMessage` sends the same one:

- `com.totallynotmalicious.WindowShadeRedux.window-state-will-change` goes out before the window
  changes, and seems to keep Xounds from playing a resize sound too. `...window-state-changed`
  goes out after it, and plays the sound.
- Both are distributed notifications with `WindowID`, `ProcessID`, `OldState`, `NewState` (0 is
  expanded), `WasInDock`, `IsInDock`, `SoundIsDue` and `SoundWasPlayed`.
- `ClassicWindow.setShaded` sends them, so pop-up windows opening and closing do too. Windows
  that come back already collapsed at start send nothing. Nor does dragging a window to the
  bottom of the screen to make a tab.
- Tests never send them, as they would play sounds.

The message is not documented. It was worked out from Xounds Redux 1.5.6, so an update could
stop it working, which would cost only the sound. It carries another app's name. Geoff
emailed the developer about it on 2027-01-01; wait for the answer before a release.

The web page's line about Xounds is in a commit of its own. Pushing it publishes the page, so
hold it until a release has these sounds.

## How to check by hand

With Xounds running, collapse and expand a window with its box, by double-clicking the title and
from the Window menu. Then open and close a pop-up window. Each should make one sound.

## Next

- **Close and zoom boxes:** `TitleBarBoxView` is a plain button to accessibility. With the close
  and zoom subroles, Xounds may play their press and release sounds.
- **Scroll bars:** `SkinnedScroller` draws and tracks its own parts, so macOS may report them in
  the wrong places.
