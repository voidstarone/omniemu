import AppKit

/// The window controller's concern the Consoles tab delegates upward.
@MainActor
protocol ConsolesTabViewDelegate: AnyObject {
    func consolesTabMarkDirty()
}

/// Consoles tab: which emulator runs which console. Lists whatever
/// `ConsoleEmulatorSelection` offers for the emulators in the draft, so a
/// new emulator shows up here without touching this view.
@MainActor
final class ConsolesTabView: NSView {
    weak var delegate: ConsolesTabViewDelegate?
    /// The user's picks, emulator id by console key. Picks for consoles
    /// not offered now are kept: their emulator may come back.
    private(set) var draft: [String: String] = [:]

    private let rows = NSStackView()
    private(set) var popUps: [NSPopUpButton] = []

    init() {
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 8

        let note = NSTextField(wrappingLabelWithString: "Automatic lists a console's games from every emulator set up for it. Pick one emulator and only its games are listed. \(LibretroSystem.optional.map(\.console.title).formatted(.list(type: .and))) run in the \(LibretroProvider.builtInName) only once you pick it; it finds games in its own folders and in those of emulators made for the console alone. Changes apply after restarting Mamer.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel("Emulator for each console"), to: stack)
        PrefsLayout.addFullWidth(note, to: stack)
        stack.addArrangedSubview(rows)
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -16),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func load(picks: [String: String], emulators: [EmulatorConfig]) {
        draft = picks
        setEmulators(emulators)
    }

    /// Offers the emulators now in the draft of the Game Sources tab.
    func setEmulators(_ emulators: [EmulatorConfig]) {
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        popUps = ConsoleEmulatorSelection(picks: draft, emulators: emulators).choices.map(makePopUp)
    }

    private func makePopUp(for choice: ConsoleEmulatorChoice) -> NSPopUpButton {
        let popUp = NSPopUpButton()
        popUp.identifier = NSUserInterfaceItemIdentifier(choice.console.key)
        popUp.target = self
        popUp.action = #selector(picked(_:))
        // Added to the menu directly: addItem(withTitle:) drops an earlier
        // item of the same name.
        popUp.menu?.addItem(NSMenuItem(title: choice.runsUnpicked ? "Automatic" : "Off", action: nil, keyEquivalent: ""))
        for emulator in choice.emulators {
            let item = NSMenuItem(title: emulator.displayName, action: nil, keyEquivalent: "")
            item.representedObject = emulator.id
            popUp.menu?.addItem(item)
        }
        let pick = draft[choice.console.key]
        let index = pick.map { popUp.indexOfItem(withRepresentedObject: $0) } ?? 0
        popUp.selectItem(at: max(index, 0))
        popUp.widthAnchor.constraint(equalToConstant: 220).isActive = true
        popUp.setAccessibilityLabel(choice.console.title)
        rows.addArrangedSubview(PrefsLayout.labeledRow(choice.console.title, controls: [popUp], labelWidth: 170))
        return popUp
    }

    @objc private func picked(_ sender: NSPopUpButton) {
        guard let key = sender.identifier?.rawValue else { return }
        draft[key] = sender.selectedItem?.representedObject as? String
        delegate?.consolesTabMarkDirty()
    }
}
