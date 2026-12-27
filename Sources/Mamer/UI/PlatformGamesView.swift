import AppKit

/// A platform's Games tab: the folders its games and artwork are in.
@MainActor
final class PlatformGamesView: NSView {
    let games: FolderListSection
    let artwork: FolderListSection

    init(draft: PlatformsDraft, onEdit: @escaping () -> Void) {
        games = FolderListSection(
            title: "Game folders",
            hint: "Double-click a path to edit it. Removing a folder leaves its files alone.",
            height: 130,
            paths: { draft.gameDirectories },
            store: { draft.gameDirectories = $0; onEdit() }
        )
        artwork = FolderListSection(
            title: "Artwork folders",
            height: 80,
            paths: { draft.artworkDirectories },
            store: { draft.artworkDirectories = $0; onEdit() }
        )
        super.init(frame: .zero)
        let stack = PrefsLayout.column(spacing: 16)
        PrefsLayout.addFullWidth(games, to: stack)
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
    }
}
