import AppKit

/// Sheet for Get Info's "Edit Controls…": the per-game MAME port
/// overrides of one game. Ports listed here replace the global controls
/// for this game only; ports left out keep the global setting, which the
/// sequence placeholders show. Save hands the overrides to `onSave`.
@MainActor
final class MAMEGameControlsSheetController: NSViewController {
    private let gameTitle: String
    private let shortName: String
    private let initialOverrides: MAMEPortOverrides
    private let globalPorts: MAMEPortOverrides
    private let onSave: (MAMEPortOverrides) -> Void
    private let editor = MAMEPortOverridesEditorView(tableHeight: 200)

    init(
        gameTitle: String,
        shortName: String,
        overrides: MAMEPortOverrides,
        globalPorts: MAMEPortOverrides,
        onSave: @escaping (MAMEPortOverrides) -> Void
    ) {
        self.gameTitle = gameTitle
        self.shortName = shortName
        self.initialOverrides = overrides
        self.globalPorts = globalPorts
        self.onSave = onSave
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        let heading = NSTextField(labelWithString: String(localized: "MAME controls for \(gameTitle)"))
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail

        let explanation = NSTextField(wrappingLabelWithString: String(localized: "Each row sets the input sequence MAME reads for one port in \(shortName) only. Ports not listed use the global controls from Preferences > Controllers; the grey text shows the global override where there is one. Join codes with OR (KEYCODE_A OR JOYCODE_1_BUTTON1); NONE unbinds a port."))
        explanation.font = .systemFont(ofSize: 11)
        explanation.textColor = .secondaryLabelColor
        explanation.preferredMaxLayoutWidth = 500

        let globalPorts = globalPorts
        editor.fallbackSequence = { globalPorts[$0] }
        editor.load(initialOverrides)

        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let save = NSButton(title: String(localized: "Save"), target: self, action: #selector(save(_:)))
        save.keyEquivalent = "\r"
        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.setViews([cancel, save], in: .trailing)

        let stack = NSStackView(views: [heading, explanation, editor, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        stack.setCustomSpacing(14, after: editor)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.widthAnchor.constraint(equalToConstant: 536),
            editor.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36),
            buttons.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -18),
        ])
        view = container
    }

    @objc private func save(_ sender: Any?) {
        // An invalid row keeps the sheet open with its error shown.
        guard let overrides = try? editor.validatedOverrides() else {
            NSSound.beep()
            return
        }
        onSave(overrides)
        close()
    }

    @objc private func cancel(_ sender: Any?) {
        close()
    }

    private func close() {
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }
}
