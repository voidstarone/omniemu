import AppKit

/// The overlay's contents: the dimmed game, what is being played, the menu
/// and the time of day.
@MainActor
final class GameOverlayView: NSView {
    private static let artworkSize = NSSize(width: 240, height: 320)

    var onChoose: ((GameOverlayMenu.Item) -> Void)?

    var artwork: NSImage? {
        didSet {
            artworkView.image = artwork
            artworkView.isHidden = artwork == nil
        }
    }

    private let session: GameOverlaySession
    private let artworkView = NSImageView()
    private let playTimeLabel = GameOverlayView.label(size: 17, color: .secondaryLabelColor)
    private let clockLabel = GameOverlayView.label(size: 28, weight: .medium)
    /// Explains the selected entry, or why it could not be carried out.
    private let detailLabel = GameOverlayView.label(size: 15, color: .secondaryLabelColor)
    private let buttons: [GameOverlayMenuButton]

    init(session: GameOverlaySession, items: [GameOverlayMenu.Item]) {
        self.session = session
        buttons = items.map { GameOverlayMenuButton(item: $0) }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        buildLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func update(_ menu: GameOverlayMenu) {
        for button in buttons {
            button.title = GameOverlayText.title(for: button.item, in: menu, emulator: session.emulatorName)
            button.isHighlightedItem = button.item == menu.selection
        }
        detailLabel.stringValue = GameOverlayText.detail(for: menu, emulator: session.emulatorName)
    }

    func showNotice(_ text: String) {
        detailLabel.stringValue = text
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: text,
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func updateTimes(now: Date) {
        clockLabel.stringValue = now.formatted(date: .omitted, time: .shortened)
        playTimeLabel.stringValue = GameOverlayText.playTime(now.timeIntervalSince(session.startedAt))
    }

    // MARK: - Layout

    private func buildLayout() {
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.isHidden = true
        artworkView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artworkView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        let title = Self.label(size: 40, weight: .bold)
        title.stringValue = session.game.displayTitle
        title.lineBreakMode = .byWordWrapping
        title.maximumNumberOfLines = 3
        title.preferredMaxLayoutWidth = 560
        let subtitle = Self.label(size: 17, color: .secondaryLabelColor)
        subtitle.stringValue = GameOverlayText.subtitle(for: session.game)

        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.maximumNumberOfLines = 3

        for button in buttons {
            button.target = self
            button.action = #selector(buttonClicked(_:))
        }

        let details = NSStackView(views: [title, subtitle, playTimeLabel] + buttons + [detailLabel])
        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 8
        details.setCustomSpacing(28, after: playTimeLabel)
        if let last = buttons.last { details.setCustomSpacing(16, after: last) }

        let content = NSStackView(views: [artworkView, details])
        content.orientation = .horizontal
        content.alignment = .centerY
        content.spacing = 40

        let hints = Self.label(size: 14, color: .secondaryLabelColor)
        hints.stringValue = GameOverlayText.hints

        for subview in [content, clockLabel, hints] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        NSLayoutConstraint.activate([
            // Room for the longest text, so the menu does not move under it.
            detailLabel.widthAnchor.constraint(equalToConstant: 480),
            detailLabel.heightAnchor.constraint(equalToConstant: 60),
            artworkView.widthAnchor.constraint(equalToConstant: Self.artworkSize.width),
            artworkView.heightAnchor.constraint(equalToConstant: Self.artworkSize.height),
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            clockLabel.topAnchor.constraint(equalTo: topAnchor, constant: 48),
            clockLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -56),
            hints.centerXAnchor.constraint(equalTo: centerXAnchor),
            hints.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -48),
        ])
    }

    private static func label(
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor = .labelColor
    ) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .monospacedDigitSystemFont(ofSize: size, weight: weight)
        label.textColor = color
        return label
    }

    @objc private func buttonClicked(_ sender: GameOverlayMenuButton) {
        onChoose?(sender.item)
    }
}

/// One menu entry; the selected one is filled with the accent colour.
@MainActor
final class GameOverlayMenuButton: NSButton {
    let item: GameOverlayMenu.Item

    var isHighlightedItem = false {
        didSet { needsDisplay = true }
    }

    override var title: String {
        didSet {
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }

    init(item: GameOverlayMenu.Item) {
        self.item = item
        super.init(frame: .zero)
        isBordered = false
        // The panel routes the keyboard itself.
        refusesFirstResponder = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 340, height: 52) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isHighlightedItem ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.1)
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()

        let text = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 19, weight: isHighlightedItem ? .semibold : .regular),
            .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: 20, y: (bounds.height - size.height) / 2))
    }
}
