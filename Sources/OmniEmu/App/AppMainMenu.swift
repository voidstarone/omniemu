import AppKit

/// Shows the recoil service status in the Game menu.
@MainActor
protocol RecoilStatusDisplay: AnyObject {
    func showRecoilStatus(_ text: String)
}

/// Shows the Game menu, which is all about light guns, only along with them.
@MainActor
protocol LightGunDisplay: AnyObject {
    func showLightGuns(offered: Bool)
}

/// Shows Sinden mode in the Game menu only along with its feature.
@MainActor
protocol SindenDisplay: AnyObject {
    func showSinden(offered: Bool)
}

/// Shows the Sinden mode state in the Game menu.
@MainActor
protocol SindenStatusDisplay: AnyObject {
    func showSindenMode(enabled: Bool)
}

/// Shows the way into cabinet mode in the View menu.
@MainActor
protocol CabinetModeDisplay: AnyObject {
    func showCabinetMode(offered: Bool)
}

/// Builds the app's main menu and owns the items whose look changes. Until
/// `install` runs, status updates are dropped (there is no item to show
/// them on yet).
@MainActor
final class AppMainMenu: RecoilStatusDisplay, SindenStatusDisplay, CabinetModeDisplay, LightGunDisplay, SindenDisplay {
    /// The app-level actions the menu items send.
    struct Actions {
        /// Unowned: menu items hold their target weakly, so the caller
        /// (the app delegate) must outlive the menu anyway. A strong copy
        /// here would end with `install` and makes the optimizer warn that
        /// the items' weak targets go nil.
        unowned let target: AnyObject
        let showAbout: Selector
        let checkForUpdates: Selector
        let showPreferences: Selector
        let toggleSindenMode: Selector
        let rescanLibrary: Selector
        let fetchMetadata: Selector
        let fetchAllMetadata: Selector
        let toggleTVLibrary: Selector
        let toggleTVPads: Selector
        let openDonationPage: Selector
    }

    private var recoilStatusItem: NSMenuItem?
    private var sindenStatusItem: NSMenuItem?
    private var cabinetItem: NSMenuItem?
    private var gameItem: NSMenuItem?

    /// Nonisolated so the app delegate can create it as a stored default.
    nonisolated init() {}

    func install(actions: Actions, in host: MenuBarHosting) {
        let mainMenu = NSMenu()
        mainMenu.addItem(submenuItem(Self.makeAppMenu(actions)))
        mainMenu.addItem(submenuItem(Self.makeEditMenu()))
        mainMenu.addItem(submenuItem(makeViewMenu()))
        mainMenu.addItem(submenuItem(Self.makeLibraryMenu(actions)))
        let gameItem = submenuItem(makeGameMenu(actions))
        gameItem.isHidden = true
        mainMenu.addItem(gameItem)
        self.gameItem = gameItem
        let windowMenu = makeWindowMenu()
        mainMenu.addItem(submenuItem(windowMenu))
        mainMenu.addItem(submenuItem(Self.makeHelpMenu(actions)))
        host.mainMenu = mainMenu
        host.windowsMenu = windowMenu
    }

    func showRecoilStatus(_ text: String) {
        recoilStatusItem?.title = text
    }

    func showSindenMode(enabled: Bool) {
        guard let item = sindenStatusItem else { return }
        if enabled {
            item.title = String(localized: "Sinden border: on")
            item.state = .on
        } else {
            item.title = String(localized: "Sinden border: off")
            item.state = .off
        }
    }

    /// A hidden item's keys do nothing either.
    func showCabinetMode(offered: Bool) {
        cabinetItem?.isHidden = !offered
    }

    func showLightGuns(offered: Bool) {
        gameItem?.isHidden = !offered
    }

    func showSinden(offered: Bool) {
        sindenStatusItem?.isHidden = !offered
    }

    private func submenuItem(_ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem()
        item.submenu = submenu
        return item
    }

    static func updatesTitle(isUpdateWaiting: Bool) -> String {
        isUpdateWaiting ? String(localized: "Update Available…") : String(localized: "Check for Updates…")
    }

    static func makeAppMenu(_ actions: Actions) -> NSMenu {
        let appMenu = NSMenu()
        let aboutItem = NSMenuItem(title: String(localized: "About OmniEmu"), action: actions.showAbout, keyEquivalent: "")
        aboutItem.target = actions.target
        appMenu.addItem(aboutItem)
        let updatesItem = NSMenuItem(title: updatesTitle(isUpdateWaiting: false), action: actions.checkForUpdates, keyEquivalent: "")
        updatesItem.target = actions.target
        appMenu.addItem(updatesItem)
        appMenu.addItem(.separator())
        let preferencesItem = NSMenuItem(title: String(localized: "Preferences"), action: actions.showPreferences, keyEquivalent: ",")
        preferencesItem.target = actions.target
        appMenu.addItem(preferencesItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Quit OmniEmu"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        return appMenu
    }

    /// Standard Edit menu, sent to the focused text field. Fields get
    /// ⌘X, ⌘C, ⌘V, ⌘A and ⌘Z only through these items.
    static func makeEditMenu() -> NSMenu {
        let editMenu = NSMenu(title: String(localized: "Edit"))
        // The field editor's undo manager answers these; AppKit declares
        // no method to take a #selector of.
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Delete"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        return editMenu
    }

    /// The library window's views, answered by the `LibraryViewController`
    /// in front, and cabinet mode, by the `MainWindowController`.
    func makeViewMenu() -> NSMenu {
        let viewMenu = NSMenu(title: String(localized: "View menu", defaultValue: "View"))
        for (index, mode) in LibraryViewMode.allCases.enumerated() {
            let item = NSMenuItem(title: mode.title, action: #selector(LibraryViewController.changeViewMode(_:)), keyEquivalent: "\(index + 1)")
            item.representedObject = mode
            viewMenu.addItem(item)
        }
        viewMenu.addItem(.separator())
        let filtersItem = NSMenuItem(title: LibraryFiltersText.toggleTitle(showsFilters: true, in: .grid), action: #selector(LibraryViewController.toggleFilters(_:)), keyEquivalent: "s")
        filtersItem.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(filtersItem)
        viewMenu.addItem(.separator())
        let cabinetItem = NSMenuItem(title: String(localized: "Enter Cabinet Mode"), action: #selector(MainWindowController.toggleCabinet(_:)), keyEquivalent: "F")
        cabinetItem.keyEquivalentModifierMask = [.command, .shift]
        cabinetItem.isHidden = true
        viewMenu.addItem(cabinetItem)
        self.cabinetItem = cabinetItem
        return viewMenu
    }

    /// Game items go up the responder chain to the focused
    /// `LibraryViewController`; Search to whichever library screen is in
    /// front (`LibrarySearchFocusing`); Rescan to the app target.
    static func makeLibraryMenu(_ actions: Actions) -> NSMenu {
        let libraryMenu = NSMenu(title: String(localized: "Library"))
        // Command-Left Arrow and a swipe do the same: see `BackGesture`.
        libraryMenu.addItem(withTitle: String(localized: "Back"), action: #selector(LibraryViewController.goBack(_:)), keyEquivalent: "[")
        libraryMenu.addItem(.separator())
        libraryMenu.addItem(withTitle: String(localized: "Launch Game"), action: #selector(LibraryViewController.launchSelectedGame(_:)), keyEquivalent: "\r")
        libraryMenu.addItem(withTitle: String(localized: "Toggle Favorite"), action: #selector(LibraryViewController.toggleFavorite(_:)), keyEquivalent: "d")
        libraryMenu.addItem(withTitle: String(localized: "Get Info"), action: #selector(LibraryViewController.showGameInfo(_:)), keyEquivalent: "i")
        let revealItem = NSMenuItem(title: String(localized: "Show in Finder"), action: #selector(LibraryViewController.showInFinder(_:)), keyEquivalent: "R")
        revealItem.keyEquivalentModifierMask = [.command, .shift]
        libraryMenu.addItem(revealItem)
        libraryMenu.addItem(withTitle: String(localized: "Remove from Library…"), action: #selector(LibraryViewController.removeFromLibrary(_:)), keyEquivalent: "")
        libraryMenu.addItem(withTitle: String(localized: "Restore Removed Games"), action: #selector(LibraryViewController.restoreRemovedGames(_:)), keyEquivalent: "")
        libraryMenu.addItem(.separator())
        libraryMenu.addItem(withTitle: String(localized: "Search"), action: #selector(LibrarySearchFocusing.focusSearch(_:)), keyEquivalent: "f")
        libraryMenu.addItem(.separator())
        let rescanItem = NSMenuItem(title: String(localized: "Rescan Library"), action: actions.rescanLibrary, keyEquivalent: "r")
        rescanItem.target = actions.target
        libraryMenu.addItem(rescanItem)
        // Holding Shift swaps in the alternate: an alternate item must
        // share the key equivalent and add a modifier, so the base item
        // cannot itself use Shift (and Command-M is Minimize).
        let fetchItem = NSMenuItem(title: fetchMetadataTitle(selected: nil), action: actions.fetchMetadata, keyEquivalent: "m")
        fetchItem.keyEquivalentModifierMask = [.command, .control]
        fetchItem.target = actions.target
        libraryMenu.addItem(fetchItem)
        let fetchAllItem = NSMenuItem(title: String(localized: "Fetch All Metadata"), action: actions.fetchAllMetadata, keyEquivalent: "m")
        fetchAllItem.keyEquivalentModifierMask = [.command, .control, .shift]
        fetchAllItem.isAlternate = true
        fetchAllItem.target = actions.target
        libraryMenu.addItem(fetchAllItem)
        libraryMenu.addItem(.separator())
        let tvItem = NSMenuItem(title: String(localized: "Show Library on TV"), action: actions.toggleTVLibrary, keyEquivalent: "")
        tvItem.target = actions.target
        libraryMenu.addItem(tvItem)
        let padsItem = NSMenuItem(title: String(localized: "Use Controllers on TV"), action: actions.toggleTVPads, keyEquivalent: "")
        padsItem.target = actions.target
        libraryMenu.addItem(padsItem)
        return libraryMenu
    }

    /// Says what the item will fetch: the selected game's metadata, or
    /// what the library is missing.
    static func fetchMetadataTitle(selected game: GameDefinition?) -> String {
        guard let game else { return String(localized: "Fetch Missing Metadata for All Games") }
        return String(localized: "Fetch Metadata for “\(game.displayTitle)”")
    }

    private func makeGameMenu(_ actions: Actions) -> NSMenu {
        let gameMenu = NSMenu(title: String(localized: "Game"))
        gameMenu.addItem(makeRecoilStatusItem())
        gameMenu.addItem(makeSindenStatusItem(actions))
        return gameMenu
    }

    /// Standard Window menu: ⌘W closes the key window (Get Info,
    /// Preferences, the library) through the responder chain.
    private func makeWindowMenu() -> NSMenu {
        let windowMenu = NSMenu(title: String(localized: "Window"))
        windowMenu.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return windowMenu
    }

    static func makeHelpMenu(_ actions: Actions) -> NSMenu {
        let helpMenu = NSMenu(title: String(localized: "Help"))
        let donationItem = NSMenuItem(title: String(localized: "Buy Me a Coffee…"), action: actions.openDonationPage, keyEquivalent: "")
        donationItem.target = actions.target
        helpMenu.addItem(donationItem)
        return helpMenu
    }

    private func makeRecoilStatusItem() -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Recoil: starting…"), action: nil, keyEquivalent: "")
        item.isEnabled = false
        recoilStatusItem = item
        return item
    }

    private func makeSindenStatusItem(_ actions: Actions) -> NSMenuItem {
        let item = NSMenuItem(title: String(localized: "Sinden border: checking…"), action: actions.toggleSindenMode, keyEquivalent: "")
        item.target = actions.target
        item.isHidden = true
        sindenStatusItem = item
        return item
    }
}
