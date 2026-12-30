import AppKit

/// The overlay's contents: the dimmed game, what is being played, the menu
/// and the time of day. In a window it is as large as fits.
@MainActor
final class GameOverlayView: NSView {
    var onChoose: ((GameOverlayMenu.Item) -> Void)? {
        didSet { statesView.onChoose = onChoose }
    }

    var artwork: NSImage? {
        didSet {
            artworkView.image = artwork
            fitToSize()
        }
    }
    /// Those of the window the overlay lies over.
    var bottomCornerRadius: CGFloat = 0 {
        didSet { layer?.cornerRadius = bottomCornerRadius }
    }

    private let session: GameOverlaySession
    private let artworkView = NSImageView()
    private let titleLabel = GameOverlayView.label()
    private let subtitleLabel = GameOverlayView.label(color: .secondaryLabelColor)
    private let playTimeLabel = GameOverlayView.label(color: .secondaryLabelColor)
    private let clockLabel = GameOverlayView.label()
    private let hintsLabel = GameOverlayView.label(color: .secondaryLabelColor)
    /// Explains the selected entry, or why it could not be carried out.
    private let detailLabel = GameOverlayView.label(color: .secondaryLabelColor)
    private let details = NSStackView()
    private let content = NSStackView()
    /// Takes the place of `content` while a state is chosen.
    private let statesView: GameOverlayStatesView
    private lazy var sizes = Sizes(
        detailWidth: detailLabel.widthAnchor.constraint(equalToConstant: 0),
        detailHeight: detailLabel.heightAnchor.constraint(equalToConstant: 0),
        artworkWidth: artworkView.widthAnchor.constraint(equalToConstant: 0),
        artworkHeight: artworkView.heightAnchor.constraint(equalToConstant: 0),
        clockTop: clockLabel.topAnchor.constraint(equalTo: topAnchor),
        clockSide: clockLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
        hintsBottom: hintsLabel.bottomAnchor.constraint(equalTo: bottomAnchor)
    )
    private let buttons: [GameOverlayMenuButton]

    init(session: GameOverlaySession, items: [GameOverlayMenu.Item], pictures: StatePictureLoading) {
        self.session = session
        statesView = GameOverlayStatesView(pictures: pictures)
        buttons = items.map { GameOverlayMenuButton(item: $0) }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        buildLayout()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func update(_ menu: GameOverlayMenu) {
        content.isHidden = menu.showsStates
        statesView.isHidden = !menu.showsStates
        if menu.showsStates { return statesView.update(menu, emulator: session.emulatorName) }
        for button in buttons {
            button.title = GameOverlayText.title(for: button.item, in: menu, emulator: session.emulatorName)
            button.isHighlightedItem = button.item == menu.selection
        }
        if buttons.contains(where: \.isTitleCutOff) { fitToSize() }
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

    override func setFrameSize(_ newSize: NSSize) {
        let isNew = newSize != frame.size
        super.setFrameSize(newSize)
        if isNew { fitToSize() }
    }

    override func layout() {
        super.layout()
        // Between the clock and the hints, which stay.
        let bottom = hintsLabel.frame.maxY + 12, side = -sizes.clockSide.constant
        statesView.frame = NSRect(
            x: side, y: bottom, width: max(bounds.width - 2 * side, 0), height: max(clockLabel.frame.minY - 12 - bottom, 0)
        )
    }

    private func buildLayout() {
        statesView.isHidden = true
        addSubview(statesView)
        artworkView.imageScaling = .scaleProportionallyUpOrDown
        artworkView.isHidden = true
        artworkView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        artworkView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)

        titleLabel.stringValue = session.game.displayTitle
        subtitleLabel.stringValue = GameOverlayText.subtitle(for: session.game)
        hintsLabel.stringValue = GameOverlayText.hints
        hintsLabel.alignment = .center
        for (label, lines) in [(titleLabel, 3), (detailLabel, 3), (hintsLabel, 2)] {
            label.lineBreakMode = .byWordWrapping
            label.maximumNumberOfLines = lines
            label.cell?.truncatesLastVisibleLine = true
        }

        for button in buttons {
            button.target = self
            button.action = #selector(buttonClicked(_:))
        }

        for view in [titleLabel, subtitleLabel, playTimeLabel] + buttons + [detailLabel] { details.addArrangedSubview(view) }
        details.orientation = .vertical
        details.alignment = .leading

        for view in [artworkView, details] { content.addArrangedSubview(view) }
        content.orientation = .horizontal
        content.alignment = .centerY

        for subview in [content, clockLabel, hintsLabel] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            addSubview(subview)
        }
        NSLayoutConstraint.activate(sizes.all + [
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            hintsLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
    }

    /// Takes the largest sizes at which nothing is cut off or overlaps.
    private func fitToSize() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let beside = artwork == nil ? nil : largestScale(showsArtwork: true)
        if let beside, beside >= GameOverlayMetrics.smallestScaleBesideArtwork { return }
        let alone = largestScale(showsArtwork: false)
        // Nothing gained: the height is what is short.
        if let beside, beside >= alone ?? 0 { apply(GameOverlayMetrics(scale: beside, showsArtwork: true)) }
    }

    /// Leaves the sizes of that scale applied, or the smallest when none fits.
    private func largestScale(showsArtwork: Bool) -> CGFloat? {
        GameOverlayMetrics.scales.first {
            let candidate = GameOverlayMetrics(scale: $0, showsArtwork: showsArtwork)
            apply(candidate)
            return fits(candidate)
        }
    }

    private func fits(_ metrics: GameOverlayMetrics) -> Bool {
        let size = content.fittingSize, clock = clockLabel.fittingSize, hints = hintsLabel.fittingSize
        let bottom = (bounds.height - size.height) / 2, right = (bounds.width + size.width) / 2
        let isBesideClock = right <= bounds.width - metrics.sideMargin - clock.width
        let top = isBesideClock ? metrics.spacing : metrics.topMargin + clock.height
        return size.width <= bounds.width - 2 * metrics.sideMargin
            && bottom >= max(metrics.topMargin + hints.height + metrics.spacing, top)
    }

    private func apply(_ metrics: GameOverlayMetrics) {
        titleLabel.font = Self.font(metrics.titleFont, .bold)
        titleLabel.preferredMaxLayoutWidth = metrics.titleWidth
        subtitleLabel.font = Self.font(metrics.subtitleFont)
        playTimeLabel.font = Self.font(metrics.subtitleFont)
        clockLabel.font = Self.font(metrics.clockFont, .medium)
        detailLabel.font = Self.font(metrics.detailFont)
        hintsLabel.font = Self.font(metrics.hintsFont)
        hintsLabel.preferredMaxLayoutWidth = bounds.width - 2 * metrics.sideMargin

        // All as wide as the widest title needs.
        let width = buttons.map { $0.width(at: metrics) }.max() ?? 0
        for button in buttons { button.setSize(metrics, width: width) }

        details.spacing = metrics.spacing
        details.setCustomSpacing(metrics.gapAboveMenu, after: playTimeLabel)
        if let last = buttons.last { details.setCustomSpacing(metrics.gapBelowMenu, after: last) }
        content.spacing = metrics.artworkGap
        artworkView.isHidden = !metrics.showsArtwork

        sizes.detailWidth.constant = metrics.detailSize.width
        sizes.detailHeight.constant = metrics.detailSize.height
        sizes.artworkWidth.constant = metrics.artworkSize.width
        sizes.artworkHeight.constant = metrics.artworkSize.height
        sizes.clockTop.constant = metrics.topMargin
        sizes.clockSide.constant = -metrics.sideMargin
        sizes.hintsBottom.constant = -metrics.topMargin
    }

    /// The constraints that follow the metrics.
    private struct Sizes {
        let detailWidth, detailHeight, artworkWidth, artworkHeight, clockTop, clockSide, hintsBottom: NSLayoutConstraint

        var all: [NSLayoutConstraint] {
            [detailWidth, detailHeight, artworkWidth, artworkHeight, clockTop, clockSide, hintsBottom]
        }
    }

    private static func label(color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.textColor = color
        return label
    }

    private static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedDigitSystemFont(ofSize: size, weight: weight)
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

    private var metrics = GameOverlayMetrics(scale: 1, showsArtwork: true)
    private var width: CGFloat = 0

    /// What the title needs, which is as wide as it gets when selected.
    func width(at metrics: GameOverlayMetrics) -> CGFloat {
        let text = NSAttributedString(string: title, attributes: Self.attributes(metrics, isSelected: true))
        return max(metrics.buttonSize.width, (text.size().width + 2 * metrics.buttonInset).rounded(.up))
    }

    var isTitleCutOff: Bool { width(at: metrics) > width }

    func setSize(_ metrics: GameOverlayMetrics, width: CGFloat) {
        self.metrics = metrics
        self.width = width
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    private static func attributes(_ metrics: GameOverlayMetrics, isSelected: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: metrics.buttonFont, weight: isSelected ? .semibold : .regular),
            .foregroundColor: NSColor.white,
        ]
    }

    override var intrinsicContentSize: NSSize { NSSize(width: width, height: metrics.buttonSize.height) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let fill = isHighlightedItem ? NSColor.controlAccentColor : NSColor.white.withAlphaComponent(0.1)
        fill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: metrics.buttonCorner, yRadius: metrics.buttonCorner).fill()

        let text = NSAttributedString(string: title, attributes: Self.attributes(metrics, isSelected: isHighlightedItem))
        let size = text.size()
        text.draw(at: NSPoint(x: metrics.buttonInset, y: (bounds.height - size.height) / 2))
    }
}
