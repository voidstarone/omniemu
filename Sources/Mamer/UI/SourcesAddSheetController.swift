import AppKit

/// The "Add Game Source" modal: a backend picker plus optional name and
/// executable. Owns its fields for the lifetime of one run and returns
/// the emulator the user described, so the tab keeps no sheet state.
@MainActor
final class SourcesAddSheetController: NSObject {
    private let backends: [String]
    private let chooseExecutable: (_ initialPath: String) -> String?

    private let backendPopup = NSPopUpButton(frame: NSRect(x: 88, y: 70, width: 320, height: 26), pullsDown: false)
    private let nameField = NSTextField(frame: NSRect(x: 88, y: 40, width: 320, height: 24))
    private let executableField = NSTextField(frame: NSRect(x: 88, y: 8, width: 240, height: 24))

    /// - Parameters:
    ///   - backends: backend ids to offer, in picker order; must not be empty.
    ///   - chooseExecutable: presents the executable open panel.
    init(backends: [String], chooseExecutable: @escaping (_ initialPath: String) -> String?) {
        self.backends = backends
        self.chooseExecutable = chooseExecutable
        super.init()
    }

    /// Runs the modal. Returns the new emulator, or nil when the user
    /// cancelled (or no backend is available).
    func runModal() -> EmulatorConfig? {
        guard let firstBackend = backends.first else { return nil }

        let alert = NSAlert()
        alert.messageText = "Add Game Source"
        alert.informativeText = "Choose a backend and optionally set its name and executable now."
        alert.accessoryView = makeAccessoryView(firstBackend: firstBackend)
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }

        return SourcesEmulatorDraft.newEmulator(
            backendID: backendPopup.titleOfSelectedItem ?? firstBackend,
            name: nameField.stringValue,
            executable: executableField.stringValue
        )
    }

    private func makeAccessoryView(firstBackend: String) -> NSView {
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 100))

        backendPopup.removeAllItems()
        backendPopup.addItems(withTitles: backends)
        backendPopup.target = self
        backendPopup.action = #selector(backendChanged(_:))

        nameField.stringValue = PreferencesModel.backendDisplayName(firstBackend)
        executableField.stringValue = ""
        executableField.placeholderString = "/path/to/emulator"

        let browseButton = NSButton(
            title: "Browse…",
            target: self,
            action: #selector(browseExecutable(_:))
        )
        browseButton.bezelStyle = .rounded
        browseButton.frame = NSRect(x: 334, y: 6, width: 76, height: 24)

        accessory.addSubview(Self.rowLabel("Backend:", y: 70))
        accessory.addSubview(backendPopup)
        accessory.addSubview(Self.rowLabel("Name:", y: 40))
        accessory.addSubview(nameField)
        accessory.addSubview(Self.rowLabel("Executable:", y: 8))
        accessory.addSubview(executableField)
        accessory.addSubview(browseButton)
        return accessory
    }

    private static func rowLabel(_ text: String, y: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.frame = NSRect(x: 0, y: y + 3, width: 80, height: 18)
        label.alignment = .right
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        return label
    }

    @objc private func backendChanged(_ sender: NSPopUpButton) {
        guard let backendID = sender.titleOfSelectedItem else { return }
        nameField.stringValue = PreferencesModel.backendDisplayName(backendID)
    }

    @objc private func browseExecutable(_ sender: NSButton) {
        guard let path = chooseExecutable(executableField.stringValue) else { return }
        executableField.stringValue = path
    }
}
