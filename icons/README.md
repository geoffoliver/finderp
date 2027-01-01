# Icons

Finderp's own icons, one large PNG each. `scripts/build-app.sh` puts a 256 pixel copy of each
in the app, which scales it for every size and screen. To change an icon, save over its file
and build again.

## Platinum

In `platinum/`, by Geoff Oliver:

| Icon | File |
|---|---|
| Folder | `folder.png` |
| Hard disk | `disk.png` |
| Network drive | `server.png` |
| Trash, empty | `trash-empty.png` |
| Trash, full | `trash-full.png` |

Still drawn in code, and could be replaced: `computer.png`. To add one, also name it in
`scripts/build-app.sh`. The alias arrow is drawn in code too, over the folder.

The open folder's dots are made from the outline of `folder.png`, without its shadow. Anything
less than about half solid counts as shadow.

## System 7

All drawn in code. Files with the same names in `system7/` would replace them, once
`build-app.sh` copies them too.

## Making one

- A square PNG with a transparent background, 256 pixels or larger. The current ones are 2048.
- Fill the square as the others do, so that icons line up with each other.
- Your own artwork, not copies of Apple's, as this repository is public.
- App and document icons come from macOS.
