# Finderp

A file browser for modern macOS with the look and feel of the classic Mac OS
Finder: Mac OS 8 and 9, or System 7. Personal project, macOS 15 or later. See
[the web page](https://geoffoliver.github.io/finderp/) and [docs/plan.md](docs/plan.md).

[Download Finderp](https://github.com/geoffoliver/finderp/releases/latest/download/Finderp.zip),
unzip it and drag it to Applications. It can update itself. Or build your own:

    scripts/test.sh                 # run the tests
    scripts/build-app.sh            # build and sign build/Finderp.app

Both use `/Applications/Xcode.app`. No fonts are bundled: Finderp uses the ones
installed on your Mac, chosen in Settings.

> There's some extras in the [`fonts`](fonts) folder to make the experience extra nice :-)

## From Terminal

    finderp             # open the current folder
    finderp ~/Work      # open another, or several
    finderp notes.txt   # show a file in its folder

To add the command, click Install beside "Terminal command" in Settings. Or by hand:

    sudo mkdir -p /usr/local/bin
    sudo ln -s /Applications/Finderp.app/Contents/Resources/bin/finderp /usr/local/bin/finderp

To remove it, `sudo rm /usr/local/bin/finderp`.

## Credits

Inspired by [Classic Mac Finder](https://classicmacfinder.com) by Ben Szymanski.
None of its code or artwork is used.

The app icon is by [exkpwn](https://macosicons.com/u/exkpwn).

## Licence

Do whatever you like with it. Finderp is in the public domain, under the
[Unlicense](LICENSE). That does not cover what other people made: the app icon is
exkpwn's, and the web page's typeface is under the
[SIL Open Font License](site/fonts/OFL.txt).
