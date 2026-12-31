import AppKit
import PlayerControl

/// The menu bar while a game's window is in front. Everything the control bar does has an entry
/// with a keyboard shortcut here; the two share the menus below.
@MainActor
final class PlayerMenuBar {
    var menu: NSMenu { shortcuts }

    private let shortcuts = ShortcutMenu()
    private var observers: [NSObjectProtocol] = []

    /// - Parameters:
    ///   - tvMenu: for a game on the TV.
    ///   - toggleFullScreen: nil for a game that covers the screen anyway.
    init(
        player: PlayerControlling, keyNames: KeyNaming, timerDisplays: TimerDisplays, notifications: NotificationCenter,
        tvMenu: TVMenu? = nil, toggleFullScreen: (@MainActor () -> Void)?,
        toggleControls: @escaping @MainActor () -> Void
    ) {
        let app = NSMenu()
        app.addItem(ActionItem(String(localized: "Quit Game"), key: "q") { [weak player] in player?.quit() })
        add(app)
        add(GameMenu(player: player, toggleFullScreen: toggleFullScreen, toggleControls: toggleControls))
        add(StatesMenu(player: player))
        if !player.discs.isEmpty { add(DiscMenu(player: player)) }
        add(ControlsMenu(player: player, keyNames: keyNames))
        add(PictureMenu(player: player))
        add(SoundMenu(player: player))
        add(TimerMenu(player: player, displays: timerDisplays))
        if player.speed != nil { add(SpeedMenu(player: player)) }
        if player.screens != nil { add(ScreensMenu(player: player)) }
        if player.performance != nil { add(PerformanceMenu(player: player)) }
        if let tvMenu { add(tvMenu) }
        shortcuts.refresh = { [weak shortcuts] in
            shortcuts?.items.forEach { ($0.submenu as? LiveMenu)?.refill() }
        }
        // The game waits while the user reads the menus.
        hold(player, true, on: NSMenu.didBeginTrackingNotification, of: notifications)
        hold(player, false, on: NSMenu.didEndTrackingNotification, of: notifications)
    }

    /// Greys out what the game cannot do any more, also while the user looks.
    func updateOpenMenus() { menu.items.forEach { $0.submenu?.update() } }

    private func add(_ submenu: NSMenu) {
        let item = NSMenuItem()
        item.submenu = submenu
        menu.addItem(item)
    }

    private func hold(
        _ player: PlayerControlling, _ isHeld: Bool, on name: Notification.Name, of notifications: NotificationCenter
    ) {
        observers.append(notifications.addObserver(forName: name, object: menu, queue: nil) { [weak player] _ in
            MainActor.assumeIsolated { player?.isHeld = isHeld }
        })
    }
}

/// Brings its submenus up to date before it looks a shortcut up in them,
/// which AppKit does only for menus that open.
private final class ShortcutMenu: NSMenu {
    var refresh: (@MainActor () -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let refresh = refresh
        MainActor.assumeIsolated { refresh?() }
        // Holding the keys down must not delete one state after another.
        // Only the volume keeps changing.
        if event.isARepeat, event.modifierFlags.contains(.command), !event.modifierFlags.contains(.numericPad) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// A menu entry that runs a closure, greyed out while it is not allowed.
final class ActionItem: NSMenuItem, NSMenuItemValidation {
    private let work: @MainActor () -> Void
    private let isAllowed: @MainActor () -> Bool

    init(
        _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
        isAllowed: @escaping @MainActor () -> Bool = { true }, action: @escaping @MainActor () -> Void
    ) {
        work = action
        self.isAllowed = isAllowed
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @MainActor @objc private func run() { work() }

    @MainActor func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { isAllowed() }
}

/// A menu that lists its entries anew whenever it opens.
@MainActor
class LiveMenu: NSMenu, NSMenuDelegate {
    private(set) weak var player: PlayerControlling?

    init(title: String, player: PlayerControlling) {
        self.player = player
        super.init(title: title)
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    /// The entries as they are now.
    func entries(for player: PlayerControlling) -> [NSMenuItem] { [] }

    func menuNeedsUpdate(_ menu: NSMenu) { refill() }

    func refill() {
        guard let player else { return }
        items = entries(for: player)
    }

    /// Holds the game and returns once the menu has closed.
    func open(above button: NSButton) {
        player?.isHeld = true
        appearance = button.effectiveAppearance
        // Filled now, because its place depends on its height.
        refill()
        let top = NSPoint(x: 0, y: button.isFlipped ? -size.height - 12 : button.bounds.height + size.height + 12)
        popUp(positioning: nil, at: top, in: button)
        player?.isHeld = false
    }
}

final class GameMenu: LiveMenu {
    private let toggleFullScreen: (@MainActor () -> Void)?
    private let toggleControls: @MainActor () -> Void

    init(
        player: PlayerControlling, toggleFullScreen: (@MainActor () -> Void)?,
        toggleControls: @escaping @MainActor () -> Void
    ) {
        self.toggleFullScreen = toggleFullScreen
        self.toggleControls = toggleControls
        super.init(title: String(localized: "Game"), player: player)
    }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        [
            ActionItem(player.isPaused ? String(localized: "Continue") : String(localized: "Pause"), key: "p") { [weak player] in player?.isPaused.toggle() },
            ResetMenu.item(for: player),
        ] + [FilmItem.item(for: player)].compactMap { $0 } + [
            .separator(),
            ActionItem(String(localized: "Show or Hide Controls"), key: "b", action: toggleControls),
        ] + (toggleFullScreen.map {
            [ActionItem(String(localized: "Full Screen"), key: "f", modifiers: [.command, .control], action: $0)]
        } ?? [])
    }
}

/// Resetting loses progress, so the bar asks for a second click and the
/// shortcut takes two modifiers.
final class ResetMenu: LiveMenu {
    static func item(for player: PlayerControlling) -> NSMenuItem {
        ActionItem(String(localized: "Reset the Game"), key: "r", modifiers: [.command, .option]) { [weak player] in player?.reset() }
    }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] { [Self.item(for: player)] }
}

/// Saves, loads and deletes states. The nine newest have shortcuts.
final class StatesMenu: LiveMenu {
    private static let thumbnailSize = NSSize(width: 96, height: 72)

    init(player: PlayerControlling) { super.init(title: String(localized: "States"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        let states = player.savedStates
        let canUse: @MainActor () -> Bool = { [weak player] in player?.canUseStates ?? false }
        var entries: [NSMenuItem] = [ActionItem(String(localized: "Save State"), key: "s", isAllowed: canUse) { [weak player] in player?.saveState() }]
        if player.hasQuickState || !states.isEmpty {
            entries += [.separator(), .sectionHeader(title: String(localized: "Load"))]
        }
        if player.hasQuickState {
            entries.append(ActionItem(GameSave.quick.title, key: "0", isAllowed: canUse) { [weak player] in player?.askToLoad(.quick) })
        }
        entries += items(for: states, modifiers: .command, isAllowed: canUse) { [weak player] in player?.askToLoad(.kept($0)) }
        if !states.isEmpty {
            let delete = NSMenuItem(title: String(localized: "Delete"), action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: String(localized: "Delete"))
            submenu.items = items(for: states, modifiers: [.command, .option]) { [weak player] in player?.delete($0) }
            delete.submenu = submenu
            entries += [.separator(), delete]
        }
        return entries
    }

    private func items(
        for states: [SavedState], modifiers: NSEvent.ModifierFlags, isAllowed: @escaping @MainActor () -> Bool = { true },
        action: @escaping @MainActor (SavedState) -> Void
    ) -> [NSMenuItem] {
        states.enumerated().map { index, state in
            let item = ActionItem(
                GameSave.kept(state).title,
                key: index < 9 ? String(index + 1) : "",
                modifiers: modifiers,
                isAllowed: isAllowed
            ) { action(state) }
            item.image = Self.thumbnail(of: state)
            return item
        }
    }

    /// Reads the file only when the menu is drawn, not for a shortcut.
    private static func thumbnail(of state: SavedState) -> NSImage? {
        let picture = NSImage(byReferencing: state.picture)
        guard picture.isValid, picture.size.width > 0 else { return nil }
        let scale = min(thumbnailSize.width / picture.size.width, thumbnailSize.height / picture.size.height)
        picture.size = NSSize(width: picture.size.width * scale, height: picture.size.height * scale)
        return picture
    }
}

final class PictureMenu: LiveMenu {
    init(player: PlayerControlling) { super.init(title: String(localized: "Picture"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        player.filters.map { filter in
            // Numbered among all filters, so a shortcut means the same in
            // games that lack one.
            // The tenth has the 0 key; any after it have none.
            let number = (PictureFilter.allCases.firstIndex(of: filter) ?? 0) + 1
            let key = number <= 10 ? String(number % 10) : ""
            let item = ActionItem(filter.title, key: key, modifiers: [.command, .control]) { [weak player] in
                player?.filter = filter
            }
            item.state = filter == player.filter ? .on : .off
            return item
        }
    }
}

/// The speed of a computer's processor, which paces many of its games.
final class SpeedMenu: LiveMenu {
    init(player: PlayerControlling) { super.init(title: String(localized: "Speed"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        guard let current = player.speed else { return [] }
        func step(_ title: String, key: String, to speed: ComputerSpeed?) -> NSMenuItem {
            ActionItem(title, key: key, isAllowed: { speed != nil }) { [weak player] in
                if let speed { player?.speed = speed }
            }
        }
        let faster = String(localized: "Faster")
        // Where plus shares its key with the equals sign, that will do, too.
        let unshifted = step(faster, key: "=", to: current.faster)
        unshifted.isHidden = true
        unshifted.allowsKeyEquivalentWhenHidden = true
        let steps = [step(faster, key: "+", to: current.faster), unshifted, step(String(localized: "Slower"), key: "-", to: current.slower)]
        return steps + [.separator()] + ComputerSpeed.allCases.map { speed in
            let item = ActionItem(
                speed.title, key: speed == .automatic ? "0" : "", modifiers: [.command, .option]
            ) { [weak player] in player?.speed = speed }
            item.state = speed == current ? .on : .off
            return item
        }
    }
}

final class SoundMenu: LiveMenu {
    private static let step: Float = 0.1
    private static let upArrow = "\u{F700}"
    private static let downArrow = "\u{F701}"

    init(player: PlayerControlling) { super.init(title: String(localized: "Sound"), player: player) }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        [
            ActionItem(String(localized: "Volume Up"), key: Self.upArrow) { [weak player] in Self.change(player, by: Self.step) },
            ActionItem(String(localized: "Volume Down"), key: Self.downArrow) { [weak player] in Self.change(player, by: -Self.step) },
        ]
    }

    private static func change(_ player: PlayerControlling?, by step: Float) {
        guard let player else { return }
        // Whole steps, so rounding errors do not add up.
        player.volume = min(max(((player.volume + step) * 10).rounded() / 10, 0), 1)
    }
}
