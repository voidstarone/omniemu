import AppKit

/// What the TV menu asks of the app, through the responder chain: the menu
/// stands in the menu bar of a game's window as well.
@MainActor
@objc protocol TVMenuActions {
    func toggleTVLibrary(_ sender: Any?)
    func toggleTVPads(_ sender: Any?)
}

/// Everything about playing on a TV.
@MainActor
final class TVMenu: NSMenu, NSMenuDelegate {
    private let macView: MacViewChoosing

    init(macView: MacViewChoosing) {
        self.macView = macView
        super.init(title: String(localized: "TV"))
        delegate = self
        refill()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    /// The games differ in what the Mac can show.
    func menuNeedsUpdate(_ menu: NSMenu) { refill() }

    private func refill() {
        items = [
            NSMenuItem(title: String(localized: "Show Library on TV"), action: #selector(TVMenuActions.toggleTVLibrary(_:)), keyEquivalent: ""),
            NSMenuItem(title: String(localized: "Use Controllers on TV"), action: #selector(TVMenuActions.toggleTVPads(_:)), keyEquivalent: ""),
            .separator(),
            .sectionHeader(title: String(localized: "Show on This Mac")),
        ] + macView.macViews.map(item)
    }

    private func item(for view: MacView) -> NSMenuItem {
        let item = ActionItem(view.title) { [macView] in macView.macView = view }
        item.state = view == macView.macView ? .on : .off
        return item
    }
}

extension MacView {
    var title: String {
        switch self {
        case .nothing: String(localized: "Nothing")
        case .duplicate: String(localized: "Same Picture as the TV")
        case .touchScreen: String(localized: "Touch Screen")
        }
    }
}
