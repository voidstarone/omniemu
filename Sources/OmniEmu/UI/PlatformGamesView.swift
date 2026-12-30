import AppKit

/// What the user answers to having removed a platform's last game folder.
enum EmptiedFoldersChoice: Equatable {
    /// Games dragged in go to the default folder from then on.
    case leaveEmpty
    case chooseFolder
}

/// A platform's Games tab: the folders its games are in.
@MainActor
final class PlatformGamesView: NSView {
    let games: FolderListSection
    let restoreButton = NSButton()
    /// Tells the user what happens without any folder. Gets the platform's
    /// name and its default folder.
    var confirmEmptied: ((_ platform: String, _ defaultFolder: String) -> EmptiedFoldersChoice)?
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
        super.init(frame: .zero)
        let stack = PrefsLayout.column(spacing: 16)
        PrefsLayout.configureButton(
            restoreButton, title: String(localized: "Restore Default Folder"), target: self, action: #selector(restoreDefault(_:))
        )
        let folders = PrefsLayout.column()
        PrefsLayout.addFullWidth(games, to: folders)
        folders.addArrangedSubview(restoreButton)
        PrefsLayout.addFullWidth(folders, to: stack)
        games.onEmptied = { [weak self] in self?.foldersEmptied() }
        copyCheckbox.target = self
        copyCheckbox.action = #selector(copyToggled(_:))
        let copying = PrefsLayout.column(spacing: 4)
        copying.addArrangedSubview(copyCheckbox)
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel(
            String(localized: "Large games take a while to copy the first time. The copies are deleted when OmniEmu quits. Get Info changes this for a single game.")
        ), to: copying)
        PrefsLayout.addFullWidth(copying, to: stack)
        PrefsLayout.pin(stack, to: self, inset: 12)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func reload(enabled: Bool) {
        games.isEnabled = enabled
        reloadFolders()
        reloadCopying()
    }

    /// Another emulator may not leave the choice, or give it back.
    func reloadCopying() {
        copyCheckbox.isEnabled = draft.selectedPlatform != nil && !draft.needsLocalGames
        copyCheckbox.state = draft.copiesRemoteGames ? .on : .off
        copyCheckbox.toolTip = draft.needsLocalGames ? GameInfoText.needsLocalGames : nil
    }

    /// The storage folder, and the default folders with it, may be elsewhere now.
    func reloadFolders() {
        games.reload()
        restoreButton.isHidden = !draft.canRestoreDefaultFolder
        restoreButton.toolTip = draft.defaultGameDirectory
    }

    private func foldersEmptied() {
        guard let platform = draft.selectedPlatform, let folder = draft.defaultGameDirectory,
              confirmEmptied?(draft.title(of: platform), folder) == .chooseFolder else { return }
        games.addFolders()
    }

    @objc private func restoreDefault(_ sender: NSButton) {
        draft.restoreDefaultFolder()
        reloadFolders()
        onEdit()
    }

    @objc private func copyToggled(_ sender: NSButton) {
        draft.copiesRemoteGames = sender.state == .on
        onEdit()
    }
}
