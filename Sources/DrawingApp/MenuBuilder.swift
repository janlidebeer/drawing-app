import AppKit

/// S21: the menu bar. Items with a nil target go through the responder chain, so Undo, Redo, zoom and the
/// tool keys reach the canvas of the frontmost window. File items go to the app delegate.
enum MenuBuilder {
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        main.addItem(submenuItem(appMenu()))
        main.addItem(submenuItem(fileMenu(target: target)))
        main.addItem(submenuItem(editMenu()))
        main.addItem(submenuItem(selectMenu()))
        main.addItem(submenuItem(toolMenu()))
        main.addItem(submenuItem(layerMenu()))
        main.addItem(submenuItem(viewMenu()))

        let window = windowMenu(target: target)
        main.addItem(submenuItem(window))
        NSApp.windowsMenu = window

        let help = NSMenu(title: "Help")
        main.addItem(submenuItem(help))
        NSApp.helpMenu = help
        return main
    }

    private static func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = [.command], target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        i.target = target
        return i
    }

    // MARK: menus

    private static func appMenu() -> NSMenu {
        let name = ProcessInfo.processInfo.processName
        let m = NSMenu(title: name)
        m.addItem(item("About \(name)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        m.addItem(.separator())
        m.addItem(item("Hide \(name)", #selector(NSApplication.hide(_:)), "h"))
        m.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        m.addItem(.separator())
        m.addItem(item("Quit \(name)", #selector(NSApplication.terminate(_:)), "q"))
        return m
    }

    private static func fileMenu(target: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "File")
        m.addItem(item("New Canvas…", #selector(AppDelegate.newDocument(_:)), "n", target: target))
        m.addItem(item("Open…", #selector(AppDelegate.openDocument(_:)), "o", target: target))

        let recent = NSMenu(title: "Open Recent")
        recent.delegate = target
        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recentItem.submenu = recent
        m.addItem(recentItem)

        m.addItem(.separator())
        m.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        m.addItem(item("Save", #selector(AppDelegate.saveDocument(_:)), "s", target: target))
        m.addItem(item("Export as PNG…", #selector(AppDelegate.exportPNG(_:)), "e", [.command, .shift], target: target))
        return m
    }

    private static func editMenu() -> NSMenu {
        let m = NSMenu(title: "Edit")
        m.addItem(item("Undo", Selector(("undo:")), "z"))
        m.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item("Cut", Selector(("cut:")), "x"))
        m.addItem(item("Copy", Selector(("copy:")), "c"))
        m.addItem(item("Paste", Selector(("paste:")), "v"))
        return m
    }

    private static func selectMenu() -> NSMenu {
        let m = NSMenu(title: "Select")
        m.addItem(item("Select All", Selector(("selectEverything:")), "a"))
        m.addItem(item("Deselect", Selector(("clearSelection:")), "d"))
        m.addItem(item("Invert Selection", Selector(("invertSelection:")), "i", [.command, .shift]))
        return m
    }

    /// Plain letter keys, as in the original's shortcut list: B paint, E erase, [ and ] brush size.
    private static func toolMenu() -> NSMenu {
        let m = NSMenu(title: "Tool")
        m.addItem(item("Paint", Selector(("selectPaint:")), "b", []))
        m.addItem(item("Erase", Selector(("selectErase:")), "e", []))
        m.addItem(item("Smudge", Selector(("selectSmudge:")), "s", []))
        m.addItem(item("Eyedropper", Selector(("selectEyedropper:")), "i", []))
        m.addItem(item("Fill", Selector(("selectFill:")), "g", []))
        m.addItem(item("Rectangle Select", Selector(("selectRectangleTool:")), "m", []))
        m.addItem(item("Ellipse Select", Selector(("selectEllipseTool:")), "o", []))
        m.addItem(item("Move", Selector(("selectMoveTool:")), "v", []))
        m.addItem(.separator())
        m.addItem(item("Swap Colours", Selector(("swapColors:")), "x", []))
        m.addItem(.separator())
        m.addItem(item("Smaller Brush", Selector(("brushSmaller:")), "[", []))
        m.addItem(item("Larger Brush", Selector(("brushLarger:")), "]", []))
        return m
    }

    private static func layerMenu() -> NSMenu {
        let m = NSMenu(title: "Layer")
        m.addItem(item("New Layer", Selector(("newLayer:")), "n", [.command, .shift]))
        m.addItem(item("Duplicate Layer", Selector(("duplicateLayer:")), "j"))
        m.addItem(item("Merge Down", Selector(("mergeLayerDown:")), "e"))
        m.addItem(item("Clear Layer", Selector(("clearLayer:")), ""))
        m.addItem(.separator())
        m.addItem(item("Lock Layer", Selector(("toggleLayerLock:")), ""))
        m.addItem(item("Alpha Lock", Selector(("toggleAlphaLock:")), ""))
        m.addItem(.separator())
        m.addItem(item("Delete Layer", Selector(("removeLayer:")), ""))
        return m
    }

    private static func viewMenu() -> NSMenu {
        let m = NSMenu(title: "View")
        m.addItem(item("Zoom In", Selector(("zoomIn:")), "="))
        m.addItem(item("Zoom Out", Selector(("zoomOut:")), "-"))
        m.addItem(item("Fit Canvas", Selector(("fitCanvas:")), "0"))
        m.addItem(item("Actual Size", Selector(("actualSize:")), "1"))
        return m
    }

    private static func windowMenu(target: AppDelegate) -> NSMenu {
        let m = NSMenu(title: "Window")
        m.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        m.addItem(item("Gallery", #selector(AppDelegate.showGallery(_:)), "g", [.command, .option], target: target))
        return m
    }
}
