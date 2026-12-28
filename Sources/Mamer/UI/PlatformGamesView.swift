import AppKit

/// A platform's Games tab: the folders its games and artwork are in.
@MainActor
final class PlatformGamesView: NSView {
    let games: FolderListSection
    let artwork: FolderListSection
    let copyCheckbox = NSButton(
        checkboxWithTitle: String(localized: "Copy games on network drives to this Mac to play them"), target: nil, action: nil
    )
    private let draft: PlatformsDraft
    private let onEdit: () -> Void

    init(draft: PlatformsDraft, onEdit: @escaping () -> Void) {
        self.draft = draft
        self.onEdit = onEdit
        games = FolderListSection(
            title: String(localized: "Game folders"),
            hint: String(localized: "Double-click a path to edit it. Removing a folder leaves its files alone."),
            height: 130,
            paths: { draft.gameDirectories },
            store: { draft.gameDirectories = $0; onEdit() }
        )
        artwork = FolderListSection(
            title: String(localized: "Artwork folders"),
            height: 80,
            paths: { draft.artworkDirectories },
            store: { draft.artworkDirectories = $0; onEdit() }
        )
        super.init(frame: .zero)
        let stack = PrefsLayout.column(spacing: 16)
        PrefsLayout.addFullWidth(games, to: stack)
        copyCheckbox.target = self
        copyCheckbox.action = #selector(copyToggled(_:))
        let copying = PrefsLayout.column(spacing: 4)
        copying.addArrangedSubview(copyCheckbox)
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel(
            String(localized: "Large games take a while to copy the first time. The copies are deleted when Mamer quits. Get Info changes this for a single game.")
        ), to: copying)
        PrefsLayout.addFullWidth(copying, to: stack)
        PrefsLayout.addFullWidth(artwork, to: stack)
        PrefsLayout.pin(stack, to: self, inset: 12)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func reload(enabled: Bool) {
        for section in [games, artwork] {
            section.isEnabled = enabled
            section.reload()
        }
        copyCheckbox.isEnabled = enabled
        copyCheckbox.state = draft.copiesRemoteGames ? .on : .off
    }

    @objc private func copyToggled(_ sender: NSButton) {
        draft.copiesRemoteGames = sender.state == .on
        onEdit()
    }
}
