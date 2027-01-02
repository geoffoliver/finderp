# Sounds from Xounds

**Status: the shading sounds are built and tested on 2027-01-01, and Geoff tried them
that day ("worked great"). The title bar boxes and scroll bars are built and tested too, but
Xounds plays nothing for them yet; see "Clicks are silent".**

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
stop it working, which would cost only the sound. It carries another app's name, but
its developer told Geoff on 2027-01-01 that Finderp may send it.

The web page's line about Xounds is in a commit of its own. Pushing it publishes the page, so
hold it until a release has these sounds.

## Title bar boxes

`TitleBarBoxView` was a plain button to accessibility. It now has the close, zoom or minimize
subrole. Accessibility has no word for collapsing, so the collapse box uses the nearest one; its
label is still "Collapse". Xounds has press and release sounds for all three boxes, but that it
chooses them by these subroles is a guess until someone listens.

## Scroll bars

macOS works out where a scroll bar's parts are by asking `NSScroller.rect(for:)`. Its own answer
gave the arrows no size, so an arrow was reported as the thumb or the track. `SkinnedScroller` now
answers with the parts as drawn, in either skin.

## Clicks are silent

On 2027-01-01 Xounds Redux 1.5.6 played nothing for clicks on controls in any app Geoff tried, even
a checkbox in TextEdit's settings. Its click sounds were on, the Platinum Sounds set has the
sounds, and restarting it did not help. So the boxes and scroll bars cannot be judged by ear yet.

Xounds also says Finderp "did not answer in time" when it attaches, and gives up after 0.5
seconds. It says the same of several other apps, mostly background helpers. Finderp was idle in a
90 second recording meant to cover some rescans, so it was not stuck. Whether this is why clicks
are silent is not known.

Raising Xounds' undocumented `XoundsAttachTimeout` setting to 5 let it register 20 events from
Finderp. Scrolling stayed silent, and Xounds' "WTF Was That?!" tab listed nothing for it. Geoff
called the Xounds work finished there.

## How to check by hand

With Xounds running and a sound set that has these sounds:

- Collapse and expand a window with its box, by double-clicking the title and from the Window
  menu. Then open and close a pop-up window. Each should make one sound; the box may add its
  press and release sounds.
- Press each title bar box, and let go both inside and outside it.
- In a folder that scrolls, press each arrow, click the track, and drag the thumb. Try both
  skins, as their arrows are in different places.
