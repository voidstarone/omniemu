import AppKit

/// Asks about dropped games in alerts and shows copying in a sheet.
@MainActor
struct GameImportPromptsImpl: GameImportPrompting {
    /// The window the games were dropped on.
    let window: () -> NSWindow?

    func chooseConsole(for files: [String], among consoles: [ImportOption]) -> String? {
        choose(
            title: files.count == 1
                ? String(localized: "Which console is this game for?")
                : String(localized: "Which console are these games for?"),
            text: files.joined(separator: "\n"), options: consoles, button: String(localized: "Add")
        )
    }

    func chooseEmulator(for console: String, among emulators: [ImportOption]) -> String? {
        choose(
            title: String(localized: "Which emulator should run \(console) games?"),
            text: String(localized: "You can change this later in Preferences > Platforms."),
            options: emulators, button: String(localized: "Choose")
        )
    }

    func chooseFolder(for console: String, among folders: [ImportFolder]) -> ImportFolder? {
        let options = folders.map { folder in
            ImportOption(id: folder.url.path, title: folder.isRemote
                ? String(localized: "\(folder.url.path) (network drive)") : folder.url.path)
        }
        let id = choose(
            title: String(localized: "Where should this \(console) game be stored?"),
            text: String(localized: "OmniEmu copies it there. The original stays where it is."),
            options: options, button: String(localized: "Copy")
        )
        return folders.first { $0.url.path == id }
    }

    func chooseBIOS(_ need: BIOSNeed, console: String, game: String, problem: String?) -> [URL]? {
        let alert = NSAlert()
        alert.messageText = String(localized: "\(console) games need a BIOS")
        var lines = [problem, String(localized: "“\(game)” is in the library, but cannot start before you add the console's BIOS file.")]
        if let hint = need.hint {
            lines.append(hint)
        } else if !need.examples.isEmpty {
            lines.append(String(localized: "It is usually called \(need.examples.formatted(.list(type: .or))). OmniEmu tells it by its contents, so any name will do."))
        }
        alert.informativeText = lines.compactMap { $0 }.joined(separator: "\n\n")
        alert.addButton(withTitle: String(localized: "Choose File…"))
        alert.addButton(withTitle: String(localized: "Skip"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose your \(console) BIOS file, or the folder it is in")
        return panel.runModal() == .OK ? panel.urls : nil
    }

    func showActivity(_ heading: String, onCancel: @escaping () -> Void) -> ImportActivityShowing {
        DelayedImportActivity(heading: heading, window: window(), onCancel: onCancel)
    }

    func report(_ report: GameImportReport) {
        let alert = NSAlert()
        alert.alertStyle = report.problems.isEmpty ? .informational : .warning
        alert.messageText = report.problems.isEmpty
            ? String(localized: "Files added to OmniEmu")
            : String(localized: "Some files were not added")
        alert.informativeText = (report.problems + report.notes).joined(separator: "\n\n")
        alert.runModal()
    }

    private func choose(title: String, text: String, options: [ImportOption], button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        for option in options {
            // Added directly: addItem(withTitle:) drops an earlier item of the same name.
            let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
            item.representedObject = option.id
            popUp.menu?.addItem(item)
        }
        popUp.setAccessibilityLabel(title)
        alert.accessoryView = popUp
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return popUp.selectedItem?.representedObject as? String
    }
}

/// Opens its sheet only once the work has gone on for a moment.
@MainActor
private final class DelayedImportActivity: ImportActivityShowing {
    private static let delay: Duration = .milliseconds(400)

    private var sheet: LocalCopySheet?
    private var opening: Task<Void, Never>?
    private var latest: LocalCopyProgress?

    init(heading: String, window: NSWindow?, onCancel: @escaping () -> Void) {
        opening = Task { [weak self] in
            try? await Task.sleep(for: Self.delay)
            guard let self, !Task.isCancelled else { return }
            sheet = LocalCopySheet(heading: heading, on: window, onCancel: onCancel)
            latest.map { sheet?.show($0) }
        }
    }

    func show(_ progress: LocalCopyProgress) {
        latest = progress
        sheet?.show(progress)
    }

    func close() {
        opening?.cancel()
        sheet?.close()
        sheet = nil
    }
}
