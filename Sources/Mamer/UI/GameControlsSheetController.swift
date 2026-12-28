import AppKit

/// The controls pane as a sheet over a game's info, for changes that
/// apply to that game only.
@MainActor
final class GameControlsSheetController: NSViewController {
    private let pane: ControlsPaneController
    private let onClose: () -> Void

    init(pane: ControlsPaneController, onClose: @escaping () -> Void) {
        self.pane = pane
        self.onClose = onClose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func loadView() {
        addChild(pane)
        let restore = NSButton(title: String(localized: "Use System Layout"), target: self, action: #selector(restore(_:)))
        let done = NSButton(title: String(localized: "Done"), target: self, action: #selector(done(_:)))
        done.keyEquivalent = "\r"
        let root = NSView()
        for view in [pane.view, restore, done] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        NSLayoutConstraint.activate([
            pane.view.topAnchor.constraint(equalTo: root.topAnchor),
            pane.view.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            pane.view.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            pane.view.widthAnchor.constraint(equalToConstant: 760),
            pane.view.heightAnchor.constraint(equalToConstant: 450),
            restore.topAnchor.constraint(equalTo: pane.view.bottomAnchor, constant: 12),
            restore.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            restore.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            done.centerYAnchor.constraint(equalTo: restore.centerYAnchor),
            done.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14),
        ])
        view = root
    }

    @objc private func restore(_ sender: Any?) {
        pane.restore()
    }

    @objc private func done(_ sender: Any?) {
        onClose()
        guard let sheet = view.window else { return }
        sheet.sheetParent?.endSheet(sheet)
    }
}
