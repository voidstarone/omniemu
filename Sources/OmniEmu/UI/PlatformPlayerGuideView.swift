import AppKit

/// "Play inside OmniEmu" in a platform's Emulator tab: draws the guide's
/// steps and reports the button that was clicked.
@MainActor
final class PlatformPlayerGuideView: NSStackView {
    private static let markerSize: CGFloat = 18

    var onAction: ((PlatformPlayerGuide.Action) -> Void)?
    /// Gets the files dragged to a step's well.
    var onDrop: (([URL]) -> Void)?

    private(set) var guide: PlatformPlayerGuide?
    private(set) var buttons: [NSButton] = []
    private(set) var well: BIOSDropWellView?
    private var actions: [PlatformPlayerGuide.Action] = []
    private var stepViews: [NSView] = []

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 10
        translatesAutoresizingMaskIntoConstraints = false
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(String(localized: "Play inside OmniEmu")), to: self)
        isHidden = true
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Nil hides the guide: the built-in player cannot run the platform.
    func show(_ guide: PlatformPlayerGuide?) {
        guard guide != self.guide else { return }
        self.guide = guide
        isHidden = guide == nil
        stepViews.forEach { $0.removeFromSuperview() }
        buttons = []
        well = nil
        actions = []
        stepViews = (guide?.steps ?? []).enumerated().map { stepView($1, number: $0 + 1) }
        stepViews.forEach { PrefsLayout.addFullWidth($0, to: self) }
    }

    private func stepView(_ step: PlatformPlayerGuide.Step, number: Int) -> NSView {
        let details = details(step)
        let row = NSStackView(views: [marker(step, number: number), details])
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 8
        // Otherwise the texts wrap as if the row were narrow.
        details.widthAnchor.constraint(equalTo: row.widthAnchor, constant: -(Self.markerSize + row.spacing)).isActive = true
        return row
    }

    private func marker(_ step: PlatformPlayerGuide.Step, number: Int) -> NSView {
        let marker: NSView
        if step.isBusy {
            let spinner = NSProgressIndicator()
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            marker = spinner
        } else {
            let image = NSImage(
                systemSymbolName: step.isDone ? "checkmark.circle.fill" : "\(number).circle",
                accessibilityDescription: step.isDone ? String(localized: "Done") : String(localized: "Step \(number)")
            )
            let view = NSImageView(image: image ?? NSImage())
            view.contentTintColor = step.isDone ? .systemGreen : .secondaryLabelColor
            marker = view
        }
        marker.translatesAutoresizingMaskIntoConstraints = false
        marker.widthAnchor.constraint(equalToConstant: Self.markerSize).isActive = true
        marker.heightAnchor.constraint(equalToConstant: Self.markerSize).isActive = true
        return marker
    }

    private func details(_ step: PlatformPlayerGuide.Step) -> NSView {
        let column = PrefsLayout.column(spacing: 4)
        PrefsLayout.addFullWidth(PrefsLayout.sectionLabel(step.title), to: column)
        PrefsLayout.addFullWidth(PrefsLayout.hintLabel(step.text), to: column)
        if let credit = step.credit {
            PrefsLayout.addFullWidth(PrefsLayout.linkLabel(credit), to: column)
        }
        if let step = step.well {
            let view = BIOSDropWellView(step) { [weak self] in self?.onDrop?($0) }
            PrefsLayout.addFullWidth(view, to: column)
            well = view
        }
        guard !step.buttons.isEmpty else { return column }
        column.addArrangedSubview(PrefsLayout.buttonRow(step.buttons.map { button in
            let view = NSButton()
            PrefsLayout.configureButton(view, title: button.title, target: self, action: #selector(clicked(_:)))
            view.isEnabled = button.isEnabled
            view.tag = actions.count
            actions.append(button.action)
            buttons.append(view)
            return view
        }))
        return column
    }

    @objc private func clicked(_ sender: NSButton) {
        guard actions.indices.contains(sender.tag) else { return }
        onAction?(actions[sender.tag])
    }
}
