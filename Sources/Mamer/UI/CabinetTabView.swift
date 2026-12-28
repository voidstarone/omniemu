import AppKit

/// The window controller's concern the Cabinet tab delegates upward.
@MainActor
protocol CabinetTabViewDelegate: AnyObject {
    func cabinetTabChanged()
}

/// Cabinet tab: which docked controllers the cabinet's control-selector
/// panel offers. One checkbox per entry of the injected catalog, so a new
/// controller shows up here without touching this view.
@MainActor
final class CabinetTabView: NSView {
    weak var delegate: CabinetTabViewDelegate?

    private let catalog: ControlChoiceCatalog
    /// Checkbox per catalog entry, in catalog order.
    private var checkboxes: [(choice: ControlChoice, button: NSButton)] = []

    init(catalog: ControlChoiceCatalog) {
        self.catalog = catalog
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Control selector")), to: stack)
        for choice in catalog.choices {
            let button = NSButton(checkboxWithTitle: choice.title, target: self, action: #selector(choiceToggled(_:)))
            button.translatesAutoresizingMaskIntoConstraints = false
            checkboxes.append((choice, button))
            PrefsLayout.addFullWidth(button, to: stack)
        }
        let note = NSTextField(wrappingLabelWithString: String(localized: "Docked controllers shown on the cabinet's Control Selector panel (P swaps panels). Shooting one filters the library to games for that controller. Changes apply to an open cabinet too."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(note, to: stack)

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

    func load(config: AppConfig) {
        let hidden = Set(config.hiddenControlChoiceIDs)
        for (choice, button) in checkboxes {
            button.state = hidden.contains(choice.id) ? .off : .on
        }
    }

    /// The tab's values as the controls hold them.
    var draft: CabinetDraft {
        CabinetDraft(
            hiddenControlChoiceIDs: checkboxes
                .filter { $0.button.state == .off }
                .map(\.choice.id)
        )
    }

    @objc private func choiceToggled(_ sender: NSButton) {
        delegate?.cabinetTabChanged()
    }
}
