import AppKit
import FinderpCore

@MainActor
enum MainMenu {
    static func build() -> NSMenu {
        let main = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            holder.submenu = menu
            main.addItem(holder)
            return menu
        }
        func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, _ object: Any? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.representedObject = object
            return item
        }
        func arrow(_ code: Int) -> String { String(UnicodeScalar(UInt32(code))!) }
        typealias Folder = FolderWindowController

        _ = menu("Finderp", [
            item("About Finderp", #selector(NSApplication.orderFrontStandardAboutPanel(_:))), .separator(),
            item("Settings…", #selector(AppDelegate.showSettings(_:)), ","), .separator(),
            item("Hide Finderp", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(),
            item("Quit Finderp", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = menu("File", [
            item("New Window", #selector(AppDelegate.newWindow(_:)), "n"),
            item("Open", #selector(Folder.openSelection(_:)), "o"),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"),
        ])
        _ = menu("Edit", [item("Select All", #selector(NSResponder.selectAll(_:)), "a")])
        _ = menu("View", [
            item("as Icons", #selector(Folder.viewAsIcons(_:)), "1"),
            item("as List", #selector(Folder.viewAsList(_:)), "2"), .separator(),
            item("Sort by Name", #selector(Folder.sortBy(_:)), "", [], SortKey.name.rawValue),
            item("Sort by Date Modified", #selector(Folder.sortBy(_:)), "", [], SortKey.modified.rawValue),
            item("Sort by Size", #selector(Folder.sortBy(_:)), "", [], SortKey.size.rawValue),
            item("Sort by Kind", #selector(Folder.sortBy(_:)), "", [], SortKey.kind.rawValue), .separator(),
            item("Refresh", #selector(Folder.refresh(_:)), "r"),
        ])
        let home = URL.homeDirectory
        func place(_ title: String, _ url: URL, _ key: String) -> NSMenuItem {
            item(title, #selector(AppDelegate.goToPlace(_:)), key, [.command, .shift], url)
        }
        let downArrow = item("Open Selection", #selector(Folder.openSelection(_:)), arrow(NSDownArrowFunctionKey))
        _ = menu("Go", [
            item("Enclosing Folder", #selector(Folder.openEnclosingFolder(_:)), arrow(NSUpArrowFunctionKey)), downArrow, .separator(),
            place("Computer", URL(fileURLWithPath: "/"), "c"), place("Home", home, "h"),
            place("Applications", URL(fileURLWithPath: "/Applications"), "a"),
            place("Desktop", home.appending(path: "Desktop"), "d"), place("Documents", home.appending(path: "Documents"), "o"),
            item("Downloads", #selector(AppDelegate.goToPlace(_:)), "l", [.command, .option], home.appending(path: "Downloads")),
        ])
        NSApp.windowsMenu = menu("Window", [
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.performZoom(_:))),
            item("Collapse Window", #selector(ClassicWindow.toggleShade(_:)), "m", [.command, .control]), .separator(),
            item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        return main
    }
}
