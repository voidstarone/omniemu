import AppKit

/// Shows a console's controller with a ring around the chosen input and
/// everything else dimmed, the way OpenEmu's controls pane does (see
/// OpenEmu-LICENSE.txt). A new controller slides in after the old one has
/// slid out.
@MainActor
final class ControllerStageView: NSView {
    /// Fired when a click changes the choice: an input id, or nil.
    var onSelect: ((String?) -> Void)?

    /// Inputs that can be chosen by clicking.
    var inputIDs: [String] = []

    var selectedInputID: String? {
        didSet {
            if selectedInputID != oldValue { showSelection(animated: true) }
        }
    }

    /// Controls held down on the player's pad.
    var pressedControlIDs: Set<String> = [] {
        didSet { model?.pressedControlIDs = pressedControlIDs }
    }

    private let accessibility: AccessibilityReading
    /// Holds the 3D models.
    private let resources: Bundle
    private let region: ConsoleNameRegion
    private let slider = NSView()
    private let ring = HighlightRingView()
    private var model: ControllerModelView?
    private var descriptor: ControllerModelDescriptor?

    private enum Slide {
        static let duration = 0.35
        static let key = "slide"
    }

    init(accessibility: AccessibilityReading, resources: Bundle, region: ConsoleNameRegion) {
        self.accessibility = accessibility
        self.resources = resources
        self.region = region
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        slider.wantsLayer = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(slider)
        Self.pin(slider, to: self)
        slider.addSubview(ring)
        Self.pin(ring, to: slider)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGradient(starting: .underPageBackgroundColor, ending: .windowBackgroundColor)?.draw(in: bounds, angle: 90)
    }

    override func layout() {
        super.layout()
        slider.layoutSubtreeIfNeeded()
        showSelection(animated: false)
    }

    // MARK: - Controllers

    func show(_ newDescriptor: ControllerModelDescriptor) {
        guard newDescriptor != descriptor else { return }
        descriptor = newDescriptor
        guard model != nil, let layer = slider.layer, window != nil,
              !accessibility.reducesMotion else {
            install(newDescriptor)
            return
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            // The user may have moved on to another controller meanwhile.
            guard let self, self.descriptor == newDescriptor else { return }
            self.install(newDescriptor)
            layer.add(Self.slide(from: self.bounds.height, to: 0), forKey: Slide.key)
        }
        layer.add(Self.slide(from: 0, to: bounds.height), forKey: Slide.key)
        CATransaction.commit()
    }

    private static func slide(from: CGFloat, to: CGFloat) -> CAAnimation {
        let animation = CABasicAnimation(keyPath: "transform.translation.y")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = Slide.duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Stays out until the next slide replaces it.
        animation.fillMode = .forwards
        animation.isRemovedOnCompletion = to == 0
        return animation
    }

    private func install(_ descriptor: ControllerModelDescriptor) {
        model?.removeFromSuperview()
        let model = ControllerModelView(descriptor: descriptor, bundle: resources, region: region)
        model.highlightsSelection = false
        model.animatesTurns = !accessibility.reducesMotion
        model.pressedControlIDs = pressedControlIDs
        model.onClick = { [weak self] in self?.clicked(at: $0) }
        model.onTurn = { [weak self] in self?.placeRing(animated: false) }
        slider.addSubview(model, positioned: .below, relativeTo: ring)
        Self.pin(model, to: slider)
        self.model = model
        slider.layoutSubtreeIfNeeded()
        showSelection(animated: false)
    }

    private static func pin(_ view: NSView, to holder: NSView) {
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: holder.topAnchor),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
        ])
    }

    // MARK: - Selection

    private func showSelection(animated: Bool) {
        guard let model, let descriptor else { return }
        let controlID = selectedInputID.flatMap { descriptor.control(forInputID: $0)?.id }
        if controlID == nil, model.selectedControlID != nil { model.turnToRest() }
        model.selectedControlID = controlID
        placeRing(animated: animated)
    }

    private func placeRing(animated: Bool) {
        let point = selectedInputID.flatMap { model?.point(forInputID: $0) }
        ring.show(at: point, animated: animated && !accessibility.reducesMotion)
    }

    /// A click on the controller picks the closest input; one outside the
    /// ring that picks nothing new lets go of the choice.
    private func clicked(at point: NSPoint) {
        guard let model else { return }
        var choice = model.inputID(at: point, among: inputIDs) ?? selectedInputID
        if choice == selectedInputID, let centre = ring.centre,
           hypot(centre.x - point.x, centre.y - point.y) > HighlightRingView.radius {
            choice = nil
        }
        if choice != selectedInputID { onSelect?(choice) }
    }

    override func mouseDown(with event: NSEvent) {
        if selectedInputID != nil { onSelect?(nil) }
    }
}

/// The ring, and the shade around it. Never takes clicks.
@MainActor
private final class HighlightRingView: NSView {
    static let radius: CGFloat = 37

    private(set) var centre: NSPoint?

    private let shade = CAShapeLayer()
    private let ring = CAShapeLayer()

    private enum Look {
        static let holeRadius: CGFloat = 33
        static let lineWidth: CGFloat = 5
        static let shadeOpacity: Float = 0.5
        static let duration = 0.25
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        shade.fillRule = .evenOdd
        shade.fillColor = .black
        shade.opacity = 0
        ring.fillColor = nil
        ring.lineWidth = Look.lineWidth
        ring.opacity = 0
        ring.shadowOpacity = 0.6
        ring.shadowRadius = 4
        ring.shadowOffset = CGSize(width: 0, height: -3)
        ring.path = Self.circle(at: .zero, radius: Look.holeRadius + Look.lineWidth / 2)
        layer?.addSublayer(shade)
        layer?.addSublayer(ring)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Moves to a point, or fades away for nil.
    func show(at point: NSPoint?, animated: Bool) {
        // Coming into view, the ring fades in on the spot.
        if let point, centre == nil { place(at: point, animated: false) }
        centre = point
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(Look.duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        shade.opacity = point == nil ? 0 : Look.shadeOpacity
        ring.opacity = point == nil ? 0 : 1
        CATransaction.commit()
        if let point { place(at: point, animated: animated) }
    }

    private func place(at point: NSPoint, animated: Bool) {
        let hole = CGMutablePath()
        hole.addRect(bounds)
        hole.addPath(Self.circle(at: point, radius: Look.holeRadius))
        colorRing()
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(Look.duration)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        if animated {
            // Shape layers do not animate their path by themselves.
            let move = CABasicAnimation(keyPath: "path")
            move.fromValue = shade.presentation()?.path ?? shade.path
            shade.add(move, forKey: "path")
        }
        shade.path = hole
        ring.position = point
        CATransaction.commit()
    }

    private func colorRing() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.strokeColor = NSColor.controlAccentColor.cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        colorRing()
    }

    private static func circle(at point: NSPoint, radius: CGFloat) -> CGPath {
        CGPath(
            ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2),
            transform: nil
        )
    }
}
