import AppKit

/// A single filter chip in the cabinet filter strip. Shows two orthogonal
/// states: active (the filter currently applies / is selected) and focused
/// (the d-pad cursor is on it). Activation comes from the cabinet input
/// paths — d-pad A and gun trigger hit tests — never from a click gesture:
/// a mouse-mode gun delivers both a real OS click and a cursor trigger for
/// one press, which would fire the chip twice and toggle the filter on and
/// straight back off.
@MainActor
final class FilterChipView: NSView {
    var title: String = "" {
        didSet { needsDisplay = true; invalidateIntrinsicContentSize() }
    }

    var isActive: Bool = false {
        didSet { needsDisplay = true }
    }

    var isFocused: Bool = false {
        didSet { needsDisplay = true }
    }

    var onActivate: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var intrinsicContentSize: NSSize {
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font]
        let size = (title as NSString).size(withAttributes: attrs)
        return NSSize(width: size.width + 44, height: 40)
    }

    private static let font = NSFont.systemFont(ofSize: 17, weight: .semibold)

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 3), xRadius: 18, yRadius: 18)

        if isActive {
            NSColor.controlAccentColor.setFill()
            path.fill()
        } else {
            NSColor(calibratedWhite: 0.16, alpha: 1).setFill()
            path.fill()
        }

        if isFocused {
            path.lineWidth = 3
            NSColor.white.setStroke()
            path.stroke()
        }

        let attrs: [NSAttributedString.Key: Any] = [
            .font: Self.font,
            .foregroundColor: isActive ? NSColor.white : NSColor(calibratedWhite: 0.85, alpha: 1),
        ]
        let text = title as NSString
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
    }
}

/// Chevron button pinned to a chip strip's edge. Always visible: shooting
/// or clicking it pages the strip toward that edge. Styled after the cabinet
/// bezel's marquee — dark glass with a glowing amber chevron. It handles
/// real clicks as well as gun hits; the strip coalesces the double
/// activation a mouse-mode gun produces (one OS click plus one cursor
/// trigger per press).
@MainActor
final class FilterStripArrowButton: NSView {
    /// -1 draws a left-pointing chevron, +1 a right-pointing one.
    private let direction: Int
    var onActivate: (() -> Void)?
    /// True while the press is held, so the shot reads visually.
    var isPressed = false {
        didSet { needsDisplay = true }
    }

    init(direction: Int) {
        self.direction = direction
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
        onActivate?()
    }

    override func mouseUp(with event: NSEvent) {
        isPressed = false
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let inset = bounds.insetBy(dx: 2, dy: 3)
        let background = NSBezierPath(roundedRect: inset, xRadius: 18, yRadius: 18)
        NSColor(calibratedWhite: isPressed ? 0.30 : 0.13, alpha: 1).setFill()
        background.fill()
        background.lineWidth = 1.5
        NSColor(calibratedWhite: 0.3, alpha: 0.8).setStroke()
        background.stroke()

        // Amber chevron with a glow matching the bezel marquee text.
        let dx = CGFloat(direction)
        let chevron = NSBezierPath()
        chevron.move(to: NSPoint(x: bounds.midX + dx * 7, y: bounds.midY + 11))
        chevron.line(to: NSPoint(x: bounds.midX - dx * 5, y: bounds.midY))
        chevron.line(to: NSPoint(x: bounds.midX + dx * 7, y: bounds.midY - 11))
        chevron.lineWidth = 3.5
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round

        let glow = NSShadow()
        glow.shadowColor = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: isPressed ? 1.0 : 0.55)
        glow.shadowBlurRadius = isPressed ? 10 : 6
        glow.set()
        NSColor(calibratedRed: 0.95, green: 0.86, blue: 0.55, alpha: isPressed ? 1.0 : 0.9).setStroke()
        chevron.stroke()
    }
}

/// Horizontal strip of filter chips. Owns chip construction, layout, focus
/// visuals, and hit testing so the cabinet controller works with plain chip
/// models and focus indices. Chevron buttons sit at both edges; shooting or
/// clicking one pages the strip toward it.
@MainActor
final class FilterChipStripView: NSView {
    private let scrollView = NSScrollView()
    private let leadingArrow = FilterStripArrowButton(direction: -1)
    private let trailingArrow = FilterStripArrowButton(direction: +1)
    private var chips: [FilterChipView] = []
    private var onActivate: ((CabinetFilterChip.Action) -> Void)?
    /// Full width of the chip row; drives the page-scroll clamp.
    private var documentWidth: CGFloat = 0
    /// Coalesces the double activation one press of a mouse-mode gun
    /// produces (OS click plus cursor trigger).
    private var lastPageScrollTime: TimeInterval = -.infinity
    private static let pageScrollCoalesceWindow: TimeInterval = 0.12

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)
        leadingArrow.translatesAutoresizingMaskIntoConstraints = false
        trailingArrow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(leadingArrow)
        addSubview(trailingArrow)

        leadingArrow.onActivate = { [weak self] in self?.pageScroll(direction: -1) }
        trailingArrow.onActivate = { [weak self] in self?.pageScroll(direction: 1) }

        NSLayoutConstraint.activate([
            leadingArrow.leadingAnchor.constraint(equalTo: leadingAnchor),
            leadingArrow.topAnchor.constraint(equalTo: topAnchor),
            leadingArrow.bottomAnchor.constraint(equalTo: bottomAnchor),
            leadingArrow.widthAnchor.constraint(equalToConstant: 40),
            trailingArrow.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingArrow.topAnchor.constraint(equalTo: topAnchor),
            trailingArrow.bottomAnchor.constraint(equalTo: bottomAnchor),
            trailingArrow.widthAnchor.constraint(equalToConstant: 40),

            scrollView.leadingAnchor.constraint(equalTo: leadingArrow.trailingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingArrow.leadingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func configure(chips models: [CabinetFilterChip], onActivate: @escaping (CabinetFilterChip.Action) -> Void) {
        self.onActivate = onActivate
        chips = models.map { model in
            let chip = FilterChipView()
            chip.title = model.title
            chip.isActive = model.isActive
            chip.onActivate = { [weak self] in
                self?.onActivate?(model.action)
            }
            return chip
        }

        let stack = NSStackView(views: chips)
        stack.orientation = .horizontal
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        let size = stack.fittingSize
        stack.frame = NSRect(
            origin: .zero,
            size: NSSize(width: max(size.width, scrollView.contentSize.width), height: 44)
        )
        scrollView.documentView = stack
        documentWidth = stack.frame.width
    }

    func setFocusedIndex(_ index: Int?) {
        for (chipIndex, chip) in chips.enumerated() {
            chip.isFocused = chipIndex == index
        }
    }

    func scrollToChip(at index: Int) {
        guard chips.indices.contains(index) else { return }
        scrollView.contentView.scrollToVisible(chips[index].frame.insetBy(dx: -8, dy: 0))
    }

    /// Pages the chip row one viewport toward `direction` (-1 left, +1 right).
    /// Coalesces activations landing within one press's lifetime: a
    /// mouse-mode gun delivers an OS click and a cursor trigger for the same
    /// shot, and both would page the strip twice.
    func pageScroll(direction: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastPageScrollTime > Self.pageScrollCoalesceWindow else { return }
        lastPageScrollTime = now
        let clipWidth = scrollView.contentView.bounds.width
        let maxX = max(0, documentWidth - clipWidth)
        guard maxX > 0 else { return }
        let origin = scrollView.contentView.bounds.origin
        let step = clipWidth * 0.8 * CGFloat(direction)
        let x = min(max(origin.x + step, 0), maxX)
        scrollView.contentView.scroll(to: NSPoint(x: x, y: origin.y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Returns the direction of the chevron under `pointInView`, or nil when
    /// the point misses both chevrons.
    func arrowDirection(atPointInView pointInView: NSPoint, from otherView: NSView) -> Int? {
        let point = convert(pointInView, from: otherView)
        if leadingArrow.convert(leadingArrow.bounds, to: self).contains(point) {
            return -1
        }
        if trailingArrow.convert(trailingArrow.bounds, to: self).contains(point) {
            return 1
        }
        return nil
    }

    func activateChip(at index: Int) {
        guard chips.indices.contains(index) else { return }
        chips[index].onActivate?()
    }

    /// Activates the chip under `pointInView`, returning true on a hit.
    func activateChip(atPointInView pointInView: NSPoint, from otherView: NSView) -> Bool {
        let point = convert(pointInView, from: otherView)
        for chip in chips {
            if chip.convert(chip.bounds, to: self).contains(point) {
                chip.onActivate?()
                return true
            }
        }
        return false
    }

    func containsChip(atPointInView pointInView: NSPoint, from otherView: NSView) -> Bool {
        let point = convert(pointInView, from: otherView)
        return chips.contains { $0.convert($0.bounds, to: self).contains(point) }
    }
}
