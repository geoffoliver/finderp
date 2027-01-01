# Aqua

Status (2026-12-31): tabled by Geoff. They agreed with the design below first. Nothing is built.

## Decided by Geoff

- The target is Mac OS X 10.4, not 10.1, which would not run in a VM.
- The icons are Geoff's own artwork, so they can go in the app and the public repository.
- Plain Aqua windows only: no toolbar, no sidebar and no brushed metal.
- The pill-shaped button at the top right toggles windowshade.

## The design

- Windows: rounded top corners, a soft shadow, faint pinstripes, and a centred title with
  the folder's icon.
- Title bar: red closes, yellow minimizes to the Dock and green zooms, on the left, with
  symbols while the mouse is over them. The pill is on the right. Minimize is new to skins.
- Scroll bars: blue gel, with both arrows together at the bottom or right.
- Lists: white and pale blue striped rows, and a blue gel heading on the sorted column.
- Text: Lucida Grande, if the Mac has it.
- Pop-up windows: 10.4 had none, so an Aqua tab is ours to design.
- Icons: simple drawn stand-ins until Geoff's are ready. Everything else is drawn in code.
- Exact colours and sizes come from 10.4 screenshots. Column view is a separate, later piece.

## Icons

Square PNGs with transparent backgrounds at 16, 32, 64, 128 and 256 pixels, named like
`folder-32.png` (or `.icns`), from `~/Downloads/aqua-icons`. At the least 16, 32 and 256.

- Needed: `folder`, `disk`, `server`, `computer`, `trash-empty`, `trash-full`, `alias-badge`
  (only the arrow, at the bottom left of an empty square).
- Nice to have: `folder-open`; and `home`, `applications`, `library`, `users`, `desktop`,
  `documents`, `movies`, `music`, `pictures`, `public`, `sites`, `favorites`. Finderp has no
  special folder icons yet, so these need support.
- App and document icons come from macOS.

`IconStore.drawn` is where the skin's icons are made.

## Reference captures

Unscaled 10.4 screenshots go in `~/Downloads/macosx`.
