import AppKit
import FinderpCore

@MainActor
enum MainMenu {
    static func build(canUpdate: Bool = false) -> NSMenu {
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
        func holder(_ title: String, _ submenu: NSMenu) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            return item
        }
        func arrow(_ code: Int) -> String { String(UnicodeScalar(UInt32(code))!) }
        typealias Folder = FolderWindowController

        _ = menu("Finderp", [
            item("About Finderp", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
        ] + (canUpdate ? [item("Check for Updates…", #selector(AppDelegate.checkForUpdates(_:)))] : []) + [
            .separator(),
            item("Settings…", #selector(AppDelegate.showSettings(_:)), ","), .separator(),
            item("Hide Finderp", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))), .separator(),
            item("Quit Finderp", #selector(NSApplication.terminate(_:)), "q"),
        ])
        _ = menu("File", [
            item("New Window", #selector(AppDelegate.newWindow(_:)), "n"),
            item("New Folder", #selector(Folder.newFolder(_:)), "n", [.command, .shift]),
            item("Open", #selector(Folder.openSelection(_:)), "o"),
            holder("Open With", OpenWithMenu { NSApp.mainWindow?.windowController as? Folder }),
            item("Close Window", #selector(NSWindow.performClose(_:)), "w"), .separator(),
            item("Get Info", #selector(Folder.getInfo(_:)), "i"),
            item("Quick Look", #selector(Folder.quickLook(_:)), "y"),
            holder("Label", Labels.menu(target: nil)), .separator(),
            item("Rename", #selector(Folder.renameSelection(_:)), "\r", []),
            item("Duplicate", #selector(Folder.duplicateSelection(_:)), "d"),
            item("Make Alias", #selector(Folder.makeAlias(_:)), "a", [.command, .control]), .separator(),
            item("Move to Trash", #selector(Folder.moveToTrash(_:)), "\u{8}"),
            item("Empty Trash…", #selector(AppDelegate.emptyTrash(_:)), "\u{8}", [.command, .shift]), .separator(),
            item("Eject", #selector(Folder.eject(_:)), "e"), .separator(),
            item("Find…", #selector(AppDelegate.find(_:)), "f"),
        ])
        // Takes the place of Copy while Option is held.
        let copyPathname = item("Copy as Pathname", #selector(Folder.copyPathname(_:)), "c", [.command, .option])
        copyPathname.isAlternate = true
        // Cut is for text only. Move Here does the same for files, more safely.
        _ = menu("Edit", [
            item("Undo", #selector(ClassicWindow.undo(_:)), "z"), item("Redo", #selector(ClassicWindow.redo(_:)), "z", [.command, .shift]), .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"), copyPathname, item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Move Here", #selector(Folder.moveHere(_:)), "v", [.command, .option]),
            item("Select All", #selector(NSResponder.selectAll(_:)), "a"),
        ])
        let arrange = NSMenu()
        for arrangement in IconArrangement.allCases { arrange.addItem(item(arrangement.title, #selector(Folder.arrangeIcons(_:)), "", [], arrangement.rawValue)) }
        _ = menu("View", [
            item("as Icons", #selector(Folder.viewAsIcons(_:)), "1"),
            item("as Small Icons", #selector(Folder.viewAsSmallIcons(_:))),
            item("as List", #selector(Folder.viewAsList(_:)), "2"), .separator(),
            item("as Window", #selector(Folder.viewAsWindow(_:))), item("as Pop-up Window", #selector(Folder.viewAsPopUpWindow(_:))), .separator(),
            item("Sort by Name", #selector(Folder.sortBy(_:)), "", [], SortKey.name.rawValue),
            item("Sort by Date Modified", #selector(Folder.sortBy(_:)), "", [], SortKey.modified.rawValue),
            item("Sort by Size", #selector(Folder.sortBy(_:)), "", [], SortKey.size.rawValue),
            item("Sort by Kind", #selector(Folder.sortBy(_:)), "", [], SortKey.kind.rawValue), .separator(),
            holder("Arrange Icons", arrange), item("Clean Up", #selector(Folder.cleanUp(_:))), .separator(),
            item("Show Hidden Files", #selector(AppDelegate.toggleHiddenFiles(_:)), ".", [.command, .shift]),
            item("Refresh", #selector(Folder.refresh(_:)), "r"),
        ])
        let home = URL.homeDirectory
        func place(_ title: String, _ url: URL, _ key: String) -> NSMenuItem {
            item(title, #selector(AppDelegate.goToPlace(_:)), key, [.command, .shift], url)
        }
        let downArrow = item("Open Selection", #selector(Folder.openSelection(_:)), arrow(NSDownArrowFunctionKey))
        _ = menu("Go", [
            item("Back", #selector(Folder.goBack(_:)), "["), item("Forward", #selector(Folder.goForward(_:)), "]"),
            item("Enclosing Folder", #selector(Folder.openEnclosingFolder(_:)), arrow(NSUpArrowFunctionKey)), downArrow, .separator(),
            place("Computer", FolderPath.computer, "c"), place("Home", home, "h"),
            place("Applications", URL(fileURLWithPath: "/Applications"), "a"),
            place("Desktop", home.appending(path: "Desktop"), "d"), place("Documents", home.appending(path: "Documents"), "o"),
            item("Downloads", #selector(AppDelegate.goToPlace(_:)), "l", [.command, .option], home.appending(path: "Downloads")),
            place("Trash", TrashPlace.system.folder, ""), .separator(),
            item("Go to Folder…", #selector(AppDelegate.goToFolder(_:)), "g", [.command, .shift]),
            item("Connect to Server…", #selector(AppDelegate.connectToServer(_:)), "k"),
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
