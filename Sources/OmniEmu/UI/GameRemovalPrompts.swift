import AppKit

/// Asks about removing games in alerts.
@MainActor
struct GameRemovalPromptsImpl: GameRemovalPrompting {
    private static let listedFiles = 6

    func chooseRemoval(of game: GameDefinition, canDeleteFiles: Bool) -> GameRemovalChoice? {
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove “\(game.displayTitle)” from the library?")
        alert.informativeText = String(localized: "Library > Restore Removed Games lists it again, as long as its files are there.")
            + "\n\n" + Self.list(game.mediaChoices.map(\.url))
        let checkbox = NSButton(checkboxWithTitle: String(localized: "Also delete the game’s files"), target: nil, action: nil)
        checkbox.isEnabled = canDeleteFiles
        checkbox.sizeToFit()
        alert.accessoryView = checkbox
        alert.addButton(withTitle: String(localized: "Remove"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return checkbox.state == .on ? .listingAndFiles : .listing
    }

    func confirmPermanentDeletion(of game: GameDefinition, _ deletion: GameFileDeletion) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "Delete the files of “\(game.displayTitle)” permanently?")
        let size = deletion.size.formatted(.byteCount(style: .file))
        alert.informativeText = String(localized: "Their drive has no Trash, so this cannot be undone. The files take up \(size).")
            + "\n\n" + Self.list(deletion.items)
        let delete = alert.addButton(withTitle: String(localized: "Delete Permanently"))
        delete.hasDestructiveAction = true
        // Return must not delete.
        delete.keyEquivalent = ""
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    func reportKept(_ files: [URL]) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Some files were kept")
        alert.informativeText = String(localized: "Other games in the library need them.") + "\n\n" + Self.list(files)
        alert.runModal()
    }

    func reportFailure(of game: GameDefinition, _ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "The files of “\(game.displayTitle)” could not be deleted")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    private static func list(_ files: [URL]) -> String {
        (files.prefix(listedFiles).map(\.path) + (files.count > listedFiles ? ["…"] : [])).joined(separator: "\n")
    }
}
