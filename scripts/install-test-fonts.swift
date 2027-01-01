// Makes the fonts given as arguments available to every program of this login.
// For GitHub's Macs, where copying files to ~/Library/Fonts is not noticed.
import CoreText
import Foundation

for path in CommandLine.arguments.dropFirst() {
    var error: Unmanaged<CFError>?
    if !CTFontManagerRegisterFontsForURL(URL(fileURLWithPath: path) as CFURL, .session, &error) {
        print("\(path): \(error?.takeRetainedValue().localizedDescription ?? "not registered")")
        exit(1)
    }
}
