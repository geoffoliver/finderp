# Ready-made downloads and updates

**Status: finished. Geoff published 0.1, the first version, on 2026-12-31, and the web page and
README link to it. Before that, Geoff updated 0.0.2 to 0.0.3 on another Mac and it "worked great"
(both since deleted).**

**To release a version:** push a tag such as `v0.2` on Geoff's word. GitHub tests, builds, signs and
notarizes it into a draft in about seven minutes. Check the draft, then Geoff publishes it as the
latest release, which the download button and updates both follow.

**To try a real update again:** publish `v0.0.2` and `v0.0.3` as pre-releases, which
`releases/latest` ignores. Install 0.0.2, point it at the newer list with
`defaults write me.geoffoliver.finderp SUFeedURL https://github.com/geoffoliver/finderp/releases/download/v0.0.3/appcast.xml`,
and choose Check for Updates…. Afterwards `defaults delete me.geoffoliver.finderp SUFeedURL`,
and delete both releases and tags.

**Fonts** (Geoff, 2026-12-31): no lookalikes. The app still includes no fonts; the web page and
README point to the repository's `fonts/` folder for people who want the original title bars.
Without them, title bars use the macOS font.

**0.2** was published on 2027-01-01 by Claude, with Geoff's go-ahead for that release.

**0.3** was published on 2027-01-01 by Claude, with Geoff's go-ahead for that release.

To hold back changes to the web page until a release is out, push the tag first and master after
publishing. The two tests that tile windows fail while this Mac's screen is locked.

To try a release build here: `scripts/release.sh 0.1 --no-notarize`.

## What and why

Anyone can download Finderp from the web page and open it without warnings or Xcode, and
get later versions from inside the app. Geoff only has to tag a version, look at the
result, and publish it.

Settled by Geoff on 2026-12-31:

- The app's ID becomes `me.geoffoliver.finderp`.
- The first public download already has Sparkle in it.
- One download for Apple silicon and Intel. GitHub builds, signs and notarizes it.

Not included: a disk image with a background picture, Homebrew, the App Store, beta
versions, partial ("delta") updates.

It has failed if a bad build reaches people without Geoff publishing it, if a signing key
leaks, or if an update interrupts a copy.

## Approaches

| Approach | For | Against |
|---|---|---|
| **GitHub makes a draft release from a tag; Geoff publishes it (chosen)** | Same clean build each time; nothing is public by accident | Keys live in GitHub's secrets |
| Tag publishes at once | One step fewer | A broken build goes straight to everyone's updater |
| Release from Geoff's Mac | Keys never leave it | Geoff asked for GitHub builds; depends on one Mac |

## Design

### The app

- `Info.plist` gets the new ID. Window positions are in `Application Support/Finderp`
  and are not affected. Settings are: they are copied once on Geoff's Mac with `defaults`,
  not by code in the app, since nobody else has a release. macOS will ask for permissions again.
- Sparkle 2 comes in as a Swift package, pinned to an exact version. Finderp is not
  sandboxed, so Sparkle's XPC services are left out.
- **Check for Updates…** goes under About Finderp, and Settings gets "Check for updates
  automatically". Sparkle asks about automatic checks itself, the first time.
- Updating quits through `applicationShouldTerminate`, as Quit does, so a running copy
  is safe. Open windows come back afterwards.
- Copies people build themselves have no update address, so they show neither the command
  nor the setting. Otherwise an update would replace someone's own build.
- Credits name Sparkle and its licence.

- **Full Disk Access** (Geoff's idea, 2026-12-31). Opening windows at the start made macOS ask
  about each place in turn, so `DiskAccessController` asks for access to everything first.
  macOS allows that only in System Settings, so the window opens the right page and watches
  for the change. Not Now is remembered; Settings has a button for later. Access is tested by
  reading macOS's own permission list, which only Full Disk Access allows.

### Building

- `scripts/build-app.sh` keeps working as now, and also puts Sparkle's framework in the
  app and signs it, innermost parts first.
- `scripts/release.sh <version>` builds for both kinds of Mac with that version, signs with
  the Developer ID and the hardened runtime, notarizes, staples, checks with `spctl`, and
  makes `Finderp.zip` and `appcast.xml`. It runs on a Mac or on GitHub.
- The hardened runtime blocks Apple events unless the app is entitled to send them. Empty
  Trash needs that, so there is an entitlements file with only
  `com.apple.security.automation.apple-events`.

### On GitHub

- **Tests** run on each push to master and on pull requests, with no secrets. A test that
  cannot work on GitHub's Macs is skipped there by name, with the reason, and still runs here.
- **Release** runs only for a `v*` tag: tests, then `release.sh`, then a *draft* release
  holding both files. The certificate goes in a temporary keychain that is deleted after.
- The runner is `xcode-27` with Xcode 27.3, the version used here.
- Publishing the draft makes it "latest". The app reads
  `releases/latest/download/appcast.xml` and the web page links to
  `releases/latest/download/Finderp.zip`, so neither changes from version to version.

### Secrets

| Name | What |
|---|---|
| `DEVELOPER_ID_P12`, `DEVELOPER_ID_PASSWORD` | The certificate with its key (base64), and the file's password |
| `NOTARY_APPLE_ID`, `NOTARY_PASSWORD` | Geoff's Apple Account and an app-specific password for it, for notarizing. Changing the account's main password cancels it, so make a new one then |
| `SPARKLE_PRIVATE_KEY` | Signs updates. **Geoff keeps a copy elsewhere:** without it, installed copies can never be updated again |

The team ID is `8F5SLDK3C7`, which is not secret. The certificate (made 2026-12-31, G2
authority) runs out on 2028-01-31; releases signed before then keep working.

Geoff puts them in; they never pass through a Claude session or the repository.

## Order of work

- **R1** New ID, tests on GitHub.
- **R2** `release.sh`, signing, notarizing, the draft release. Needs the certificate and the app-specific
  password.
- **R3** Sparkle: command, setting, appcast. Needs Sparkle's key.
- **R4** Try a real update between two pre-releases, which "latest" ignores. Try the
  download on another Mac or a new user account, and Empty Trash in it. Then the web page
  and README get the download, and the first version is published on Geoff's word.

The Intel half is built but there is no Intel Mac to try it on; the web page should not
promise more than that.
