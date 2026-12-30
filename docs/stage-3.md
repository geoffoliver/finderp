# Stage 3: disks and network shares

Expands Stage 3 of [plan.md](plan.md), which stays the authority on behaviour.
Stage 3 is approved. Tests are written before the code they cover.

**Status: 3a is built, tested and committed (2026-12-30). Geoff tried
ejecting and it worked.
3b is next. 3b and 3c are not started.**

## Pieces

Each ends with a working app and is a good place to clear.

| | Piece | Proved by |
|---|---|---|
| 3a | Eject and free space | Tests with a pretend ejector and small disk images, then by hand |
| 3b | Connect to Server, recent servers, Bonjour browsing | Tests with a pretend mounter, then a real share |
| 3c | Slow and lost connections: loading, disconnected, Retry | An artificially slow loader, then a real share while disconnecting it |

## 3a: eject and free space

- Eject is in the File menu (Cmd-E) and in a disk's right-click menu, after Open.
  It is off for the startup disk. With nothing selected in a disk's own window, it
  ejects that disk.
- macOS does the ejecting (`DiskEjector`, in FinderpCore), away from the main thread.
  `FileCommands` cannot eject anything unless given `DiskEjector.system`, and only
  `FileCommands.shared` is, so no window test can eject a real disk.
- Tried with disk images on 2026-12-30: ejecting one volume of a disk that has two
  ejects both without asking. So Finderp asks first and names the others.
- A volume on the startup disk's own device is only unmounted, never ejected with
  its neighbours.
- A disk that Finderp is copying to or from is not ejected. It says why.
- When a disk goes, its windows close.
- With one disk selected, the strip says how much is free, in either view. That is
  asked in the background when the disk is selected, because macOS can take a third
  of a second for each disk. Listing disks reads only `FileItem.capacity`. A list's Size column says how much each disk holds, not
  what is free, because an expanded disk's files share that column.
- If something is using the disk, Finderp names it. macOS's own words for that are
  not meant for people.
- Dragging a disk to the Trash ejects it, as on a classic Mac.

## 3b: connecting (not started)

- `Connect to Server…` (Cmd-K) in the Go menu: a plain macOS window like Go to
  Folder, with an address, recent servers, and servers found nearby.
- An address without a scheme means `smb://`. Never keep a password, or save one
  that was typed in an address.
- Mount with `NetFSMountURLAsync`, which shows macOS's own sign-in and share
  windows. Error -128 means the person cancelled: say nothing. The returned mount
  points are opened as windows.
- Closing the window while connecting calls `NetFSMountURLCancel`. Its block is then
  never called, so a waiting continuation must be resumed by us.
- Bonjour: `_smb._tcp`, only while the window is open. `Info.plist` needs
  `NSLocalNetworkUsageDescription` and `NSBonjourServices`.

## 3c: slow and lost connections (not started)

- `DirectoryLoader.readDisk` asks every disk about itself, so one lost server holds
  up the whole computer window. Servers should be described from `getfsstat` with
  `MNT_NOWAIT` (see `MountedDisks`), which never waits.
- `FolderModel` reads once at a time, and a stuck read cannot be cancelled. Retry
  has to abandon it rather than wait for it.
- Decide what happens to windows when macOS drops a server by itself. 3a closes them
  for any disk that goes, and the plan wants a disconnected state with Retry.
- Copying to a server that refuses extended attributes may fail (from Stage 2).
- Done when pulling the network during a copy leaves the source intact, shows a
  clear error, and the rest of the app stays responsive.
- Needs Geoff: a Windows or Samba share to test with, then a Mac.

## Tried by hand (3a)

Geoff tried ejecting on 2026-12-30 and said it looked good, without saying which of
these were covered: eject from the File menu, the right-click menu and Cmd-E, with a real USB stick or a
disk image; dragging a disk to the Trash in the Dock and to the Trash window; a disk
with an open document; and the free space in the strip.

## Checking

`scripts/test.sh` runs everything (320 tests, about 30 seconds, mostly macOS
detaching disk images). Tests that make disk images run in processes of their own,
because they hold up others. That is the `disks` list, or `windows` for `EjectTests`.
Neighbour detection was also checked on a real image with an HFS+ and an APFS volume.

## Asked by Geoff: sounds from Xounds (2026-12-30)

Xounds plays sounds for resizing and icon clicks in Finderp, but not for scrolling or
window controls. Geoff thinks it listens to accessibility events, and it is not
urgent. Not investigated with Xounds itself. What the code shows:

- `ClassicWindow` is borderless, so macOS reports no close, zoom or minimize button
  for it. `TitleBarBoxView` is a plain button without the close or zoom subrole.
- `SkinnedScroller` handles the mouse itself, and says nothing to accessibility.
- To try: report the boxes as the window's close and zoom buttons, with subroles, and
  announce scroll bar changes. VoiceOver would gain from this too.
