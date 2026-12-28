import AppKit

/// One screen of the setup assistant: a dark box with a title and content in
/// the middle of the window, and the Back and Next buttons below it.
@MainActor
final class SetupPanelView: NSView {
    private static let panelSize = NSSize(width: 560, height: 390)
    private static let margin: CGFloat = 20
    private static let inset: CGFloat = 18

    var onBack: (() -> Void)?
    var onNext: (() -> Void)?

    let nextButton: SetupButton

    /// - Parameter hasBack: False on the first screen.
    init(title: String, content: NSView, next: String = String(localized: "Next"), tint: SetupButton.Tint = .blue, hasBack: Bool = true) {
        nextButton = SetupButton(title: next, tint: tint)
        super.init(frame: .zero)
        build(title: title, content: content, hasBack: hasBack)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// The small print every screen explains itself with.
    static func body(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.isSelectable = false
        return label
    }

    private func build(title: String, content: NSView, hasBack: Bool) {
        let panel = Self.box(fill: NSColor(white: 0.12, alpha: 0.82), radius: 10)
        let inset = Self.box(fill: NSColor(white: 0, alpha: 0.35), radius: 5)
        let heading = NSTextField(labelWithString: title)
        heading.font = .boldSystemFont(ofSize: 14)
        let backButton = SetupButton(title: String(localized: "Back"), tint: .gray)
        backButton.isHidden = !hasBack
        backButton.target = self
        backButton.action = #selector(backClicked)
        nextButton.keyEquivalent = "\r"
        nextButton.target = self
        nextButton.action = #selector(nextClicked)

        for view in [heading, content] {
            view.translatesAutoresizingMaskIntoConstraints = false
            inset.addSubview(view)
        }
        [inset, backButton, nextButton].forEach(panel.addSubview)
        addSubview(panel)
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: centerYAnchor),
            panel.widthAnchor.constraint(equalToConstant: Self.panelSize.width),
            panel.heightAnchor.constraint(equalToConstant: Self.panelSize.height),

            inset.topAnchor.constraint(equalTo: panel.topAnchor, constant: Self.margin),
            inset.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: Self.margin),
            inset.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -Self.margin),
            inset.bottomAnchor.constraint(equalTo: nextButton.topAnchor, constant: -17),

            backButton.leadingAnchor.constraint(equalTo: inset.leadingAnchor),
            backButton.centerYAnchor.constraint(equalTo: nextButton.centerYAnchor),
            nextButton.trailingAnchor.constraint(equalTo: inset.trailingAnchor),
            nextButton.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -Self.margin),

            heading.topAnchor.constraint(equalTo: inset.topAnchor, constant: Self.inset),
            heading.leadingAnchor.constraint(equalTo: inset.leadingAnchor, constant: Self.inset),
            content.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 8),
            content.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: inset.trailingAnchor, constant: -Self.inset),
            content.bottomAnchor.constraint(lessThanOrEqualTo: inset.bottomAnchor, constant: -Self.inset),
        ])
    }

    private static func box(fill: NSColor, radius: CGFloat) -> NSView {
        let box = NSView()
        box.wantsLayer = true
        box.layer?.backgroundColor = fill.cgColor
        box.layer?.cornerRadius = radius
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        box.translatesAutoresizingMaskIntoConstraints = false
        return box
    }

    @objc private func backClicked() { onBack?() }
    @objc private func nextClicked() { onNext?() }
}
