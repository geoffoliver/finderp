# Stage 3: disks and network shares

Expands Stage 3 of [plan.md](plan.md), which stays the authority on behaviour.
Stage 3 is approved. Tests are written before the code they cover.

**Status: 3a and 3b are built, tested and tried by Geoff (2026-12-30).
3c is built and tested with pretend servers. It has not met a real one yet.**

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

## 3b: connecting

- `Connect to Server…` (Cmd-K) in the Go menu: a plain macOS window like Go to
  Folder (`ServerWindowController`), with an address, up to 10 recent servers, and
  servers found nearby. Clicking a server fills in the address, double-clicking
  connects. Delete or a right-click removes a recent one.
- `ServerAddress`: an address without a scheme means `smb://`, and Windows'
  `\\server\share` works. `text`, which is shown and remembered, never has a
  password. `url`, used only to connect, does if one was typed.
- `ServerConnector` mounts with `NetFSMountURLAsync`, which shows macOS's own sign-in
  and share windows. Error -128 means the person cancelled, so Finderp says nothing.
  Whatever was mounted opens as windows. A share already connected just opens.
- Closing the window while connecting calls `NetFSMountURLCancel`. macOS then never
  calls back, so `MountRequest` answers instead.
- `ServerBrowser` looks for `_smb._tcp` with Bonjour, only while the window is open.
  This Mac is left out, because macOS will not connect to itself. If Finderp may not
  use the local network, the list says where to allow it.
- `AppDelegate` connects and browses only if given `.system` and `.bonjour`, as
  `main.swift` does. So no window test can reach a real server.

## Tried by hand (3b)

Geoff tried 3b on 2026-12-30 and said everything works great, without saying which
of these were covered: a real sign-in, choosing among several shares, a server chosen from
Nearby (also one with spaces or dots in its name), macOS's question about the local
network, closing the window during sign-in, a share already connected, a wrong
password, and an address of a folder inside a share.

## New windows can show the computer

Asked for by Geoff, 2026-12-30. In Settings, "New windows show" offers the computer,
under the Mac's own name.

## 3c: slow and lost connections

- A folder on a server that says nothing for 10 seconds (`DirectoryLoader.patience`)
  is `.disconnected`: its window says so, with Try Again. The reading carries on, so
  the folder comes back by itself if the server does. Local disks have no limit.
- `FolderModel` keeps the items it knew, so the selection and expanded folders
  survive. Commands on them are off while they are out of sight.
- `reload` never starts a second reading. `retry` (Try Again and Refresh) abandons a
  stuck one. Each reading has its own thread, because a stuck one can keep it for minutes.
- If macOS drops a server, its windows stay, disconnected, and Try Again connects
  again through macOS (`FolderModel.reconnect`). Quiet refreshing never connects. If
  the share comes back in any other way, its windows follow.
- Windows still close when a disk is ejected in Finderp, or a local disk goes. A server
  ejected in Apple's Finder counts as lost, because macOS does not say which it was.
- A folder left behind where a server was mounted is never shown as empty, and never
  copied into.
- The computer window describes servers from `getfsstat` alone, so a lost one cannot
  hold it up. Servers have no date there.
- When a connection is lost during an operation, the remaining items fail at once
  instead of each waiting, and originals stay. A partial copy (`.finderp-<id>`) can be
  left on the server, because it cannot be reached to remove it.
- Quitting waits 10 seconds for an operation that will not stop, then asks.

## To try by hand (3c)

Needs a Windows or Samba share, then a Mac.

- Turn off Wi-Fi, or pull the cable, with a server window open: in both views, and
  with the server expanded in the computer window. Other windows must stay usable.
- Do the same during a large copy to the server, and a large move from it. Check
  the originals, the message, Stop, and quitting.
- Then bring the network back, with and without Try Again.
- Copy a file with a label to each kind of server. Some refuse extended attributes,
  and such copies may fail (from Stage 2). No disk here refuses them, so nothing has
  been changed for this.
- See which error a lost server gives. `LostConnection.codes` lists the known ones.

## Tried by hand (3a)

Geoff tried ejecting on 2026-12-30 and said it looked good, without saying which of
these were covered: eject from the File menu, the right-click menu and Cmd-E, with a real USB stick or a
disk image; dragging a disk to the Trash in the Dock and to the Trash window; a disk
with an open document; and the free space in the strip.

## Checking

`scripts/test.sh` runs everything (362 tests, about 30 seconds, mostly macOS
detaching disk images). Tests that make disk images run in processes of their own,
because they hold up others. That is the `disks` list, or `windows` for `EjectTests`.
`SlowServerTests` and `LostServerTests` use pretend servers. Pulling the network during
a copy is stood in for by a disk image detached by force. Six rules of 3c were broken on
purpose in scratch copies, and a test caught each one. Neighbour detection was also checked on a real image with an HFS+ and an APFS volume.

## Asked by Geoff: sounds from Xounds (2026-12-30)

Xounds plays sounds for resizing and icon clicks in Finderp, but not for scrolling or
window controls. Geoff thinks it listens to accessibility events, and it is not
urgent. Since investigated: see [sounds.md](sounds.md). What the code showed then:

- `ClassicWindow` is borderless, so macOS reports no close, zoom or minimize button
  for it. `TitleBarBoxView` is a plain button without the close or zoom subrole.
- `SkinnedScroller` handles the mouse itself, and says nothing to accessibility.
- To try: report the boxes as the window's close and zoom buttons, with subroles, and
  announce scroll bar changes. VoiceOver would gain from this too.
