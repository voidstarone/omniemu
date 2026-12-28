import AppKit

/// Shows the recoil service status in the Game menu.
@MainActor
protocol RecoilStatusDisplay: AnyObject {
    func showRecoilStatus(_ text: String)
}

/// Shows the Sinden mode state in the Game menu.
@MainActor
protocol SindenStatusDisplay: AnyObject {
    func showSindenMode(enabled: Bool)
}

/// Builds the app's main menu and owns its two status items. Until
/// `install` runs, status updates are dropped (there is no item to show
/// them on yet).
@MainActor
final class AppMainMenu: RecoilStatusDisplay, SindenStatusDisplay {
    /// The app-level actions the menu items send.
    struct Actions {
        /// Unowned: menu items hold their target weakly, so the caller
        /// (the app delegate) must outlive the menu anyway. A strong copy
        /// here would end with `install` and makes the optimizer warn that
        /// the items' weak targets go nil.
        unowned let target: AnyObject
        let showPreferences: Selector
        let toggleSindenMode: Selector
        let rescanLibrary: Selector
        let fetchMetadata: Selector
        let fetchAllMetadata: Selector
    }

    private var recoilStatusItem: NSMenuItem?
    private var sindenStatusItem: NSMenuItem?

    /// Nonisolated so the app delegate can create it as a stored default.
    nonisolated init() {}

    func install(actions: Actions, in app: NSApplication) {
        let mainMenu = NSMenu()
        mainMenu.addItem(submenuItem(makeAppMenu(actions)))
        mainMenu.addItem(submenuItem(Self.makeEditMenu()))
        mainMenu.addItem(submenuItem(makeLibraryMenu(actions)))
        mainMenu.addItem(submenuItem(makeGameMenu(actions)))
        let windowMenu = makeWindowMenu()
        mainMenu.addItem(submenuItem(windowMenu))
        app.mainMenu = mainMenu
        app.windowsMenu = windowMenu
    }

    func showRecoilStatus(_ text: String) {
        recoilStatusItem?.title = text
    }

    func showSindenMode(enabled: Bool) {
        guard let item = sindenStatusItem else { return }
        if enabled {
            item.title = "Sinden border: on"
            item.state = .on
        } else {
            item.title = "Sinden border: off"
            item.state = .off
        }
    }

    private func submenuItem(_ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem()
        item.submenu = submenu
        return item
    }

    private func makeAppMenu(_ actions: Actions) -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Mamer", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let preferencesItem = NSMenuItem(title: "Preferences", action: actions.showPreferences, keyEquivalent: ",")
        preferencesItem.target = actions.target
        appMenu.addItem(preferencesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Mamer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return appMenu
    }

    /// Standard Edit menu, sent to the focused text field. Fields get
    /// ⌘X, ⌘C, ⌘V, ⌘A and ⌘Z only through these items.
    static func makeEditMenu() -> NSMenu {
        let editMenu = NSMenu(title: "Edit")
        // The field editor's undo manager answers these; AppKit declares
        // no method to take a #selector of.
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return editMenu
    }

    /// Game items go up the responder chain to the focused
    /// `LibraryViewController`; Search to whichever library screen is in
    /// front (`LibrarySearchFocusing`); Rescan to the app target.
    private func makeLibraryMenu(_ actions: Actions) -> NSMenu {
        let libraryMenu = NSMenu(title: "Library")
        libraryMenu.addItem(withTitle: "Launch Game", action: #selector(LibraryViewController.launchSelectedGame(_:)), keyEquivalent: "\r")
        libraryMenu.addItem(withTitle: "Toggle Favorite", action: #selector(LibraryViewController.toggleFavorite(_:)), keyEquivalent: "d")
        libraryMenu.addItem(withTitle: "Get Info", action: #selector(LibraryViewController.showGameInfo(_:)), keyEquivalent: "i")
        let revealItem = NSMenuItem(title: "Show in Finder", action: #selector(LibraryViewController.showInFinder(_:)), keyEquivalent: "R")
        revealItem.keyEquivalentModifierMask = [.command, .shift]
        libraryMenu.addItem(revealItem)
        libraryMenu.addItem(withTitle: "Remove from Library", action: #selector(LibraryViewController.removeFromLibrary(_:)), keyEquivalent: "")
        libraryMenu.addItem(.separator())
        libraryMenu.addItem(withTitle: "Search", action: #selector(LibrarySearchFocusing.focusSearch(_:)), keyEquivalent: "f")
        libraryMenu.addItem(.separator())
        let rescanItem = NSMenuItem(title: "Rescan Library", action: actions.rescanLibrary, keyEquivalent: "r")
        rescanItem.target = actions.target
        libraryMenu.addItem(rescanItem)
        // Holding Shift swaps in the alternate: an alternate item must
        // share the key equivalent and add a modifier, so the base item
        // cannot itself use Shift (and Command-M is Minimize).
        let fetchItem = NSMenuItem(title: Self.fetchMetadataTitle(selected: nil), action: actions.fetchMetadata, keyEquivalent: "m")
        fetchItem.keyEquivalentModifierMask = [.command, .control]
        fetchItem.target = actions.target
        libraryMenu.addItem(fetchItem)
        let fetchAllItem = NSMenuItem(title: "Fetch All Metadata", action: actions.fetchAllMetadata, keyEquivalent: "m")
        fetchAllItem.keyEquivalentModifierMask = [.command, .control, .shift]
        fetchAllItem.isAlternate = true
        fetchAllItem.target = actions.target
        libraryMenu.addItem(fetchAllItem)
        return libraryMenu
    }

    /// Says what the item will fetch: the selected game's metadata, or
    /// what the library is missing.
    static func fetchMetadataTitle(selected game: GameDefinition?) -> String {
        guard let game else { return "Fetch Missing Metadata for All Games" }
        return "Fetch Metadata for “\(game.displayTitle)”"
    }

    private func makeGameMenu(_ actions: Actions) -> NSMenu {
        let gameMenu = NSMenu(title: "Game")
        let cabinetItem = NSMenuItem(title: "Enter Cabinet Mode", action: #selector(MainWindowController.toggleCabinet(_:)), keyEquivalent: "F")
        cabinetItem.keyEquivalentModifierMask = [.command, .shift]
        gameMenu.addItem(cabinetItem)
        gameMenu.addItem(.separator())
        gameMenu.addItem(makeRecoilStatusItem())
        gameMenu.addItem(makeSindenStatusItem(actions))
        return gameMenu
    }

    /// Standard Window menu: ⌘W closes the key window (Get Info,
    /// Preferences, the library) through the responder chain.
    private func makeWindowMenu() -> NSMenu {
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return windowMenu
    }

    private func makeRecoilStatusItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Recoil: starting…", action: nil, keyEquivalent: "")
        item.isEnabled = false
        recoilStatusItem = item
        return item
    }

    private func makeSindenStatusItem(_ actions: Actions) -> NSMenuItem {
        let item = NSMenuItem(title: "Sinden border: checking…", action: actions.toggleSindenMode, keyEquivalent: "")
        item.target = actions.target
        sindenStatusItem = item
        return item
    }
}
