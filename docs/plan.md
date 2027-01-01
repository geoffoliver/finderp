# Finderp: design and plan

Status: **approved by Geoff 2026-12-29.** Stage 1 and the Mac OS 9 look are done.
**Stage 1b, folder expansion and the list view's look, is done; Geoff
tried it on 2026-12-30.** See [list-view.md](list-view.md).
**Stage 2, managing files, is done; Geoff tried it all on 2026-12-30.** See
[stage-2.md](stage-2.md). **Stage 3, disks and network shares, is built**, and 3c
still needs trying with a real share. See [stage-3.md](stage-3.md). **Stage 4, settings and
System 7, is done.** See [stage-4.md](stage-4.md).
Written 2026-12-29.

## What this is and why

A file browser for modern macOS that can be used the way Finder is used every
day (open applications, manage files, reach network shares), with the look and
feel of the classic Mac OS Finder. Platinum (Mac OS 8/9) is the main skin,
System 7 is the alternative, and Aqua comes later.

It follows from `../classic-mac-finder`, an Objective-C System 7 lookalike by
Ben Szymanski. That app only browses folders, and its appearance is hardcoded
into its views, so we chose a new codebase over extending it.

### Requested

- Usable in place of Finder: open apps, manage files, use network shares
- Skins: Platinum (preferred), System 7, possibly Aqua
- The right fonts
- Different views, windowshade, settings, right-click menus

### Not goals

- Replacing Apple's Finder process or the desktop. Finder keeps running, and
  "Show in Finder" in other apps will normally still open it.
- Reskinning other apps, Open/Save dialogs, or the system menu bar.
- The App Store. This began as a personal app for Geoff only; a web page and
  releases on GitHub are now planned for later (Geoff, 2026-12-30). It is
  unsandboxed because it needs broad file access.

### What would make this a failure

- Losing or silently overwriting a file
- Freezing on a slow or disconnected server
- Looking right but being too awkward to use daily

When authenticity and everyday use conflict, everyday use wins.

## Approaches considered

1. **New Swift + AppKit app with native controls and custom drawing (chosen).**
   Selection, keyboard handling, drag and drop, and accessibility start from
   AppKit. Some controls take work to look authentic.
2. **New app with every control hand-drawn.** Most exact pixels, but scrolling,
   text editing, selection and accessibility must all be rebuilt.
3. **Rebuild the old app piece by piece.** Keeps history and a running app, but
   nearly everything gets replaced while working around the old structure.

## Default choices

Claude proposed these and Geoff did not object. They are easy to revisit.

| Call | Reason |
|---|---|
| Name is "Finderp", bundle ID `me.geoffoliver.finderp` | From the folder name |
| Each folder opens in its own window by default, with a setting to reuse one window with Back/Forward | The classic behaviour, with a modern option |
| New windows open to the home folder | More useful daily than the disk root; make it a setting |
| Real app and document icons, with classic icons for folders, disks and Trash | Apps stay recognisable; a "classic icons for everything" option can follow |
| Modern shortcuts (Space for Quick Look, Cmd-Delete for Trash, Return to rename) | Matches existing Finder habits |
| Labels map to macOS tags | They stay visible in Apple's Finder |
| Minimum macOS 15 | Development Mac runs macOS 27; older support adds testing |

## Architecture

A Swift package, which opens directly in Xcode, plus a script that assembles
and signs `Finderp.app`. No third-party dependencies, except Sparkle later.

| Target | Responsibility | Must not |
|---|---|---|
| `FinderpCore` | Items, directory loading, watching, sorting, file operations, volumes, saved window state | Import AppKit views or know about skins |
| `FinderpSkin` | `Skin` protocol, metrics, colors, fonts, drawing for each skin | Read files or hold app state |
| `Finderp` | Windows, views, menus, settings, drag and drop | Hardcode colors, sizes or fonts that belong to a skin |

Tests: `FinderpCoreTests` and `FinderpSkinTests`.

### Files and folders

- `FileItem` is an immutable value with URL, name, kind, size, dates, package
  flag, alias flag and tags. **Packages such as `.app` open; they are not
  browsed as folders** (Show Package Contents is a context-menu command).
- Loading runs off the main thread, delivers results in batches and can be
  cancelled. Closing a window cancels its load. No file call that might touch
  a network volume runs on the main thread.
- Local folders are watched with FSEvents. Changes made on a server by other
  machines may not be reported, so network folders also refresh when their
  window becomes active and on a slow timer.
- Per-folder state (window frame, view, sort, icon positions, shaded) is keyed
  by volume identifier plus path. The old app used device number plus folder
  name, so same-named folders shared state. Store it in Application Support,
  not in `.DS_Store`.

### File operations

- All changes go through one `FileOperationQueue`, off the main thread, with
  progress, cancel and per-item errors.
- Use `FileManager` and `copyfile(3)` (which provides progress and cloning).
  Never shell out to `mv`, `cp` or `rm`.
- Never overwrite silently. Conflicts offer Keep Both, Replace, Skip and Stop.
  Replace moves the old item to the Trash where the volume supports it.
- Delete uses `FileManager.trashItem`. If a volume has no Trash, common on
  network shares, ask explicitly before deleting permanently.
- A cross-volume move is copy, check that the copy finished, then remove the
  source. Cancelling leaves the source intact and removes the partial copy.
- Rename, move, copy, duplicate, new folder and trash support undo. Empty Trash
  and permanent deletion do not, and the confirmation says so.

### Network shares

- Connect to Server accepts `smb://` and other URLs macOS can mount, with
  recent servers. Mount with NetFS asynchronously so macOS handles sign-in and
  saved passwords. Finderp never stores passwords.
- Browse nearby servers with Bonjour (`_smb._tcp`). This needs the local
  network usage description and Bonjour services keys in `Info.plist`.
- Mounted volumes appear beside local disks and can be ejected.
- If a server disappears, its windows show a disconnected state with Retry.

### Windows and skins

- Borderless `NSWindow` with our own frame view: title bar, close box, zoom
  box, collapse box, grow box. It must handle moving, resizing, key/main state,
  multiple displays, Spaces and the Window menu, because a borderless window
  does not get all of this for free.
- Windowshade collapses to the title bar on the collapse box or a double-click,
  and restores the exact previous frame.
- Content: `NSCollectionView` for icon views, `NSTableView`/`NSOutlineView` for
  lists, and a skinned `NSScroller`, all inside `NSScrollView`.
- A `Skin` supplies metrics, palette, fonts and drawing functions. Switching
  skin redraws open windows without a restart and preserves selection.
- Right-click menus are real `NSMenu`s so keyboard control and accessibility
  work. Skinning their appearance is optional later work.

### Fonts

Geoff's decision: **bundle no fonts.** Use fonts installed on the Mac, chosen in
Settings.

- Each skin has two font roles, each with a family and size: **system** (title
  bars, buttons) and **views** (icon labels, lists). Choices are saved per skin.
- Defaults: Platinum uses Charcoal and Geneva; System 7 uses Chicago and Geneva.
- Geneva and Chicago are installed on Geoff's Mac. Charcoal was not as of
  2026-12-29; Geoff plans to install a copy.
- Fallback order for the system role: chosen font, skin default, Chicago, then
  the macOS system font. The views role falls back to Geneva, then the macOS
  system font. A missing font must never crash the app (the old app
  would crash without Chicago), and Settings says when a fallback is in use.
- The picker lists installed families, updates open windows immediately, and
  notices newly installed fonts, so adding Charcoal needs no code change.
- Offer a "Smooth text" switch per role. Compare it on and off at small sizes on
  Retina and non-Retina displays: the installed fonts are outlines, so they may
  not match the original bitmaps exactly.

### Permissions and signing

- Full Disk Access is needed for places such as the Trash and some Library
  folders. Explain it on first need, link to the right settings pane, and keep
  working without it.
- Sign development builds with a stable local identity. Ad-hoc signing can
  make macOS ask for permissions again after each rebuild.

### Reuse from the old project

Nothing is ported. The System 7 skin is measured from screenshots or from System
7 running in an emulator, the way Platinum was, and not from the old app's
colors, measurements or drawings (Geoff, 2026-12-30). Keep the README's credit to
Ben Szymanski for the idea. The old app's file operations are no model either:
they pass `file://` strings to shell tools and use a misspelled Trash path. Do
not bundle artwork or sounds copied from Mac OS.

## Stages

Each stage ends with an app that runs. Check it with Geoff before the next.

### Stage 1: a Platinum browser that opens things

1. Create the package, three targets, test targets, `.gitignore`, `README`,
   and `scripts/build-app.sh`.
   *Check: the script produces an app that launches with a menu bar.*
2. `FileItem` and `DirectoryLoader`. Tests: hidden files, packages, aliases,
   broken links, unreadable folders, cancellation, 10,000 items.
3. Sorting by name (natural order), size, kind and date, with tests.
4. `Skin` protocol and the Platinum title bar, boxes, borders and scrollbars.
   Add rendered-image tests at 1x and 2x. Include font lookup with fallbacks,
   and a small Settings window with the font picker. Test missing fonts.
5. `ClassicWindow`: move, resize, zoom, close, active/inactive, windowshade.
   Test frame calculations, including shade and restore near screen edges.
6. Icon view with single, multiple and rubber-band selection, type-to-select
   and arrow keys.
7. List view with sortable, resizable columns.
8. Open apps, documents and folders; resolve aliases; one window per folder.
9. `FolderWatcher` and `WindowStateStore`, with tests including two folders
   that share a name.

**Done when:** you can browse from home, launch an app, open a document, switch
views, shade a window, and see a file added elsewhere appear by itself.

### Stage 1b: folder expansion and the list view's look

Approved by Geoff 2026-12-29, to be done before Stage 2 because renaming,
dragging and selecting must work on items inside expanded folders. Details are
in [list-view.md](list-view.md).

1. Triangles expand folders in place, to any depth. Each folder loads in the
   background when expanded, is watched, and sorts with the list.
2. Arrow keys expand and collapse; Option includes everything inside.
3. Expanded folders are remembered, and items from several can be selected.
4. Match Mac OS 9's list view: grey rows, darker sorted column, sort direction
   button, column alignment, and dates with weekdays.

**Done when:** you can work several levels deep in one list window, reopen it as
you left it, and it looks right beside the Mac OS 9 screenshot.

### Stage 2: managing files

1. `FileOperationQueue` with tests for every rule in File operations,
   including conflicts, cancellation, permission errors and a full disk.
   **Tests only touch temporary folders they create.**
2. New Folder, rename in place, Duplicate, Make Alias, Move to Trash, undo.
3. Copy/paste and drag and drop, within Finderp and to and from other apps:
   move within a volume, copy across volumes, Option copies, Cmd moves,
   spring-loaded folders.
4. Right-click menus, kept simple. Contents approved by Geoff 2026-12-30:
   - File or folder: Open, Open With, Get Info, Quick Look, Copy, Rename,
     Duplicate, Make Alias, Label, Move to Trash.
   - Empty space: New Folder, Paste, View, Get Info.
   - No Share or Services.
   - Several items, and disks: also approved; see [stage-2.md](stage-2.md).
5. Get Info (Apple's own window), Quick Look, progress and conflict windows.
6. Trash window and Empty Trash with confirmation.
7. Labels are the Mac's own tags: show them on icons and in lists, set them
   from menus, and never keep a separate list (Geoff, 2026-12-29).
8. Settings for spring-loaded folders (on or off, and the delay).

**Done when:** a normal session of organising files never needs Apple's Finder.

### Stage 3: disks and network shares

1. Eject and free space in the computer window, which already lists disks and
   follows mounting (built with Stage 1b).
2. Connect to Server (Cmd-K), recent servers, Bonjour browsing. Geoff is happy
   with macOS's own dialogs here (2026-12-30): use a plain address window of ours
   and macOS's sign-in window, which NetFS shows.
3. Slow and lost connections: loading state, disconnected state, Retry. Test
   with an artificially slow loader, then a real share while disconnecting it.

**Done when:** pulling the network during a copy leaves the source intact, shows
a clear error, and the rest of the app stays responsive.

### Stage 4: settings and System 7

1. More settings: skin, icon size, calculated folder sizes, windows per folder, start folder,
   extensions, windowshade on double-click.
2. System 7 skin, switching live. Get screenshots or an emulated System 7 first,
   and hold the drawing to pixel values read from them, as for Platinum.
3. Search, using Spotlight where indexed and a cancellable name search elsewhere.
4. Small icon view, icon arrangement, Clean Up.

### Stage 5: Aqua and extras

Aqua was tabled by Geoff on 2026-12-31. Its agreed design is in [aqua.md](aqua.md).

Aqua skin (pinstripes, gel buttons, column view), then optional interface
sounds, popup folder tabs, and skinned context menus. All artwork is drawn
fresh.

**Pop-up windows** (asked for by Geoff, 2026-12-30; done). The brief is
[popup-windows.md](popup-windows.md). As in Mac OS 8 and 9, and shown in [popup-windows.png](reference/popup-windows.png):

- View > as Pop-up Window, or dragging a window to the bottom of the screen, turns
  it into one. A tab with the folder's name takes the place of the title bar, and
  the window is anchored to the bottom of the screen.
- Clicking the tab closes the window down to the tab, and clicking it again opens it.
- Dragging the tab left or right moves it along the bottom. Dragging it up makes an
  ordinary window again.
- Tabs sit at the true bottom of the screen, even where the Dock covers them.

### Icons redrawn from the originals

Geoff wants icons closer to the originals, at larger sizes too, committed and shipped with
the app, and no copyrighted icons in the public repository (2026-12-30).

- The originals were extracted on 2026-12-30 from Geoff's Mac OS copy in SheepShaver to
  `~/Downloads/macos8-icons`, outside the repository: pictures by resource ID, numbered
  contact sheets, and the script that made them. They are for reference only.
- Scaled-up copies are still Apple's artwork, so they stay out too. What gets committed is
  drawn fresh in code, as `PlatinumSkin` does now, not traced or converted from their pixels.
- Geoff chose which to redraw and how on 2026-12-30. That is piece 4b of
  [stage-4.md](stage-4.md).

### Nice to have: dark mode

Suggested by Geoff, 2026-12-30. The classic Mac OS had no dark mode, so the colours are
ours to invent. Best done after the System 7 skin, once two skins have shown what a
skin needs to be able to change.

- A dark version belongs to a skin: same shapes and measurements, different colours.
  `PlatinumSkin` has many colours inside its drawing code, which would first move to a
  set of colours that can be swapped. The light one must stay as measured, and
  `PlatinumSkinTests` holds it to that.
- A setting: Light, Dark, or the same as the Mac. Open windows change at once.
- Today `ClassicWindow` is fixed to the light appearance, and `NameEditor` always draws
  black on white. Both would follow the setting.
- To look at with care: labels over dark rows, icons with dark outlines, the hard window
  shadow, and dimmed or selected items.
- Choose the colours with Geoff from pictures before building it.

### Open a folder from Terminal

Asked for by Geoff, 2027-01-01, and built that day: `finderp .` or `finderp ~/Work` opens
that folder in Finderp. The brief is [terminal-command.md](terminal-command.md).

### Next: sounds

Asked for by Geoff, 2027-01-01, as the piece after the Terminal command. Geoff misses the
sound effects for moving windows, shading and unshading them, closing them and so on.

- They called it "the xounds stuff". Xounds plays such sounds in other apps, and already plays
  some in Finderp. What is known is in [stage-3.md](stage-3.md), "sounds from Xounds".
- Settled by Geoff, 2027-01-01: help Xounds notice Finderp's own windows, if that can be made to
  work. They would rather not extract sounds and ship them. Start by finding out what Xounds
  listens to. Finderp playing its own sounds is only the fallback.
- Finderp does not bundle sounds copied from Mac OS.

### Later: a web page

Asked for by Geoff, 2026-12-30, in case other people want to play with Finderp. A
single page on GitHub Pages, with screenshots, a list of features, and so on.

**Published 2026-12-30 from `site/`, with Geoff's agreement:** https://geoffoliver.github.io/finderp/.
Geoff asked for a retro design with something
like Apple Garamond.

- **Updating the page is part of finishing any piece of work** (Geoff, 2026-12-30): before the
  commit, add what is new to the text, make the pictures again, and look at the page in a browser.
- `site/index.html` is the whole page. Open it in a browser to see it. The two windows on it
  can be dragged and collapsed, and buttons above them switch between the Mac OS 9 and System 7 pictures.
- The typeface is EB Garamond narrowed by `scripts/make-site-font.py`, under the Open Font
  License. Apple Garamond itself is Apple's, so putting it in the repository is Geoff's to decide.
- `FINDERP_SITE=$PWD/site/pictures scripts/test.sh --filter picturesForTheWebPage` makes the
  pictures again, from an invented folder.
- `.github/workflows/site.yml` publishes the page whenever `site/` changes on master.
- The licence is the Unlicense (Geoff wants people free to do anything). The page says there is
  no download yet; add one when there are signed releases.

Rules:

- Take screenshots of single windows showing sample folders, never Geoff's own files.
- Include the credits from the README.
- An app from a web page needs a Developer ID signature
  and Apple's notarization to open without warnings. Otherwise people build it themselves.

### Later: builds on GitHub and updates with Sparkle

Asked for by Geoff, 2026-12-30. GitHub builds the releases, and Finderp updates
itself from them with Sparkle. Builds come first, because Sparkle needs releases to read.

1. **Tests and builds on GitHub Actions.** Run `scripts/test.sh` on each push, and build
   the app. Some tests need a screen, disk images or fonts that GitHub's Macs may lack, so
   expect to sort those out.
2. **Releases.** A version tag builds, signs, notarizes and attaches a zipped app to a
   GitHub release. The version in `Info.plist` comes from the tag.
3. **Sparkle.** Check for Updates… in the Finderp menu, and a setting for automatic
   checks. Sparkle reads a list of versions (an "appcast"), not GitHub's releases page, so
   the release build also makes that file and publishes it with the release.

- Sparkle would be Finderp's first third-party dependency, an exception Geoff asked for.
  `build-app.sh` must then put its framework inside the app and sign it.
- Sparkle's private signing key, the Developer ID certificate and Apple's notarization
  password live in GitHub's secrets, never in the repository. Keep a copy of Sparkle's key
  elsewhere, because installed copies trust only updates signed with it.
- The repository is already public (checked 2026-12-30), so Sparkle can read its releases
  without a token.
- Geoff has a paid Apple developer membership (2026-12-30), so releases can be signed with
  a Developer ID certificate and notarized. Whether that certificate exists yet is not checked.
- Updating must not interrupt a copy: quitting to update goes through the same check as Quit.

## Matching Mac OS 9

Geoff runs Mac OS 9 in SheepShaver, and the Platinum skin is measured from it.
`PlatinumSkinTests` holds the drawing to pixel values read from its screen, so
change those only against a new capture. Icons are drawn fresh in the same style.

- Text is drawn in whole points without smoothing, using Geneva 10's original
  letter widths. "Smooth text" in Settings gives ordinary macOS text.
- Command-clicking a title shows the folders above it, up to the Mac itself.
- Windows open and close with six outlines, each 1.4 times as far along.
- The Settings window is an ordinary macOS window (Geoff, 2026-12-29).
- Not yet compared with the real thing: inactive list headings, pressed scroll
  arrows, collapsed windows, and a list sorted in reverse.
- `docs/reference/` holds the screenshots and the tools for reading exact pixels
  from them. [list-view.md](list-view.md) explains how to use them.

## How we work

Geoff clears the conversation between pieces of work to save tokens, then says
"let's go" to carry on (agreed 2026-12-29). So nothing may live only in the
conversation:

- Each piece of work has a brief in `docs/`: what is approved, decisions made,
  what is still unchecked, and how to check it.
- The status at the top of this plan names the current brief.
- Anything needed later is moved out of temporary folders into the project.
- When a piece of work ends, update these, then say it is a good time to clear.
- On "let's go", read the status and the brief, and start. Work marked approved
  does not need approving again.

## Working rules

- Capture only the window being checked, never a region of the screen. Other
  windows can hold private information.
- Write the test first for core logic. Test looks with rendered images plus a
  check in the running app.
- Any change that can delete or replace files gets a test for its failure and
  cancel paths before it is connected to a menu.
- Before each stage, expand it into small tasks against the code as it stands.

## Answered questions

- **What network shares are used?** Mainly SMB shares on Windows and Linux
  servers, and also other Macs on the network (Geoff, 2026-12-29). Stage 3 tests
  Windows and Linux (Samba) shares first, then a Mac. All three connect with
  `smb://`, which is also what macOS File Sharing uses. Expect differences:
  many servers have no Trash, some do not report changes, and Windows and Samba
  shares may reject names or lose tags that a Mac share accepts.
