# Stage 1 tasks: a Platinum browser that opens things

Expands Stage 1 of [plan.md](plan.md), which stays the authority. Tests are
written before the code they cover.

Run tests with `scripts/test.sh`, build with `scripts/build-app.sh`. Both use
`/Applications/Xcode.app` directly, because the selected developer directory is
the Command Line Tools.

| # | Task | Main files | Proved by |
|---|---|---|---|
| 1 | Package, scripts, README | `Package.swift`, `scripts/` | Signed app launches |
| 2 | Items and loading | `FileItem`, `DirectoryLoader`, `FolderModel` | Hidden files, packages, aliases, broken links, unreadable folder, cancellation, 10,000 items |
| 3 | Sorting | `FolderSort` | Natural order, each key, ties |
| 4 | Skin and fonts | `Skin`, `PlatinumSkin`, `FontResolver` | Rendered images at 1x and 2x, missing-font fallbacks |
| 5 | Window | `WindowGeometry`, `ClassicWindow` | Shade and restore, off-screen frames, zoom |
| 6 | Icon view | `IconViewController`, `TypeSelect` | Type-select tests, running app |
| 7 | List view | `ListViewController` | Running app |
| 8 | Opening | `ItemOpener`, `AppDelegate` | Alias chains, loops, broken aliases |
| 9 | Watching and saved state | `FolderWatcher`, `WindowStateStore` | File added elsewhere, two folders with one name, damaged state file |

## Decisions made while expanding

- A third test target, `FinderpTests`, covers window behaviour, because
  `ClassicWindow` lives in the app target.
- `/Applications` also lists `/System/Applications`, as Apple's Finder does.
  Otherwise Calculator, Mail and others would appear to be missing.
- Clicks that need the disk (resolving aliases, finding saved window state) run
  off the main thread. If a server is slow to answer, the window opens anyway
  with a default frame.
- A refresh never clears a window. Old contents stay until new ones are ready.
- A damaged saved-state file is set aside, not deleted.
