import AppKit
import LibretroPlayerLib

/// The player's menu bar. Everything the control bar does has an entry
/// with a keyboard shortcut here; the two share the menus below.
@MainActor
final class PlayerMenuBar {
    var menu: NSMenu { shortcuts }

    private let shortcuts = ShortcutMenu()
    private var observers: [NSObjectProtocol] = []

    init(player: PlayerControlling, notifications: NotificationCenter, toggleControls: @escaping @MainActor () -> Void) {
        let app = NSMenu()
        app.addItem(ActionItem(String(localized: "Quit Game"), key: "q") { [weak player] in player?.quit() })
        add(app)
        add(GameMenu(player: player, toggleControls: toggleControls))
        add(StatesMenu(player: player))
        add(PictureMenu(player: player))
        add(SoundMenu(player: player))
        shortcuts.refresh = { [weak shortcuts] in
            shortcuts?.items.forEach { ($0.submenu as? LiveMenu)?.refill() }
        }
        // The game waits while the user reads the menus.
        hold(player, true, on: NSMenu.didBeginTrackingNotification, of: notifications)
        hold(player, false, on: NSMenu.didEndTrackingNotification, of: notifications)
    }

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

/// A menu entry that runs a closure.
final class ActionItem: NSMenuItem {
    private let work: @MainActor () -> Void

    init(
        _ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command,
        action: @escaping @MainActor () -> Void
    ) {
        work = action
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @MainActor @objc private func run() { work() }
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
}

final class GameMenu: LiveMenu {
    private let toggleControls: @MainActor () -> Void

    init(player: PlayerControlling, toggleControls: @escaping @MainActor () -> Void) {
        self.toggleControls = toggleControls
        super.init(title: String(localized: "Game"), player: player)
    }

    override func entries(for player: PlayerControlling) -> [NSMenuItem] {
        [
            ActionItem(player.isPaused ? String(localized: "Continue") : String(localized: "Pause"), key: "p") { [weak player] in player?.isPaused.toggle() },
            ResetMenu.item(for: player),
            .separator(),
            ActionItem(String(localized: "Show or Hide Controls"), key: "b", action: toggleControls),
        ]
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
        var entries: [NSMenuItem] = [ActionItem(String(localized: "Save State"), key: "s") { [weak player] in player?.saveState() }]
        if player.hasQuickState || !states.isEmpty {
            entries += [.separator(), .sectionHeader(title: String(localized: "Load"))]
        }
        if player.hasQuickState {
            entries.append(ActionItem(String(localized: "Quick State"), key: "0") { [weak player] in player?.loadQuickState() })
        }
        entries += items(for: states, modifiers: .command) { [weak player] in player?.load($0) }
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
        for states: [SavedState], modifiers: NSEvent.ModifierFlags, action: @escaping @MainActor (SavedState) -> Void
    ) -> [NSMenuItem] {
        states.enumerated().map { index, state in
            let item = ActionItem(
                state.date.formatted(date: .abbreviated, time: .standard),
                key: index < 9 ? String(index + 1) : "",
                modifiers: modifiers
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
            let number = (PictureFilter.allCases.firstIndex(of: filter) ?? 0) + 1
            let item = ActionItem(filter.title, key: String(number), modifiers: [.command, .control]) { [weak player] in
                player?.filter = filter
            }
            item.state = filter == player.filter ? .on : .off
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
