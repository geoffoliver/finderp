# Opening folders from Terminal

**Status: built and tested on 2027-01-01, as approved by Geoff that day ("sounds like a great
plan"), and released in 0.2. Geoff has not yet said how the Install button went.**

`finderp .` or `finderp ~/Work` opens that folder in Finderp.

## What it does

- `finderp` alone opens the current folder. Each folder opens in its own window, or its window
  comes forward.
- A file is shown selected in its folder, never opened. Several files in one folder share its window.
- A path with nothing there gets a message in Terminal, and the others still open. The command
  then ends with status 1. Names with spaces or a leading dash work, so there are no options.
- More than ten windows are asked about first, as elsewhere in Finderp.

## Approaches

| Approach | For | Against |
|---|---|---|
| **A script inside the app that runs macOS's `open` (chosen)** | Small; updates keep it current | Needs a link in a folder on the `PATH` |
| A compiled tool | Could talk to the app directly | More to build and sign for the same result |
| A shell alias | Nothing to install | Everyone sets it up themselves |

## How it works

- `scripts/finderp` is copied to `Contents/Resources/bin/finderp`. It follows its own link to
  find the app it is in, makes each path absolute, and hands them all over in one go.
- Paths arrive before the app has finished starting. They wait until the old windows are back,
  and until Full Disk Access has been answered, and then open in front.
- `TerminalCommand` makes the link at `/usr/local/bin/finderp`, which is on everyone's `PATH`.
  It asks for an administrator's password only if it has to. It replaces a link to another copy
  of Finderp, but never anything else. It refuses while macOS runs the app from a temporary
  place, as it does with a download that has not been moved.

## Checked

- `TerminalCommandTests` covers the script, the link and the app. They never ask for a password.
- A copy of the real app was opened by the script: from a cold start, already running, with a
  name starting with a dash, with a missing path, and with two files.
- **Not checked:** the real password window, because only Geoff can type into it. Click Install
  in Settings, then run `finderp .` in a new Terminal window.

To check in a copy that leaves the real Finderp's windows alone, give it another bundle ID and set
`CFFIXED_USER_HOME` under `LSEnvironment` in its `Info.plist`, then sign it again.
