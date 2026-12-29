import AppKit

/// Full-screen view that frames the game grid like the inside of an arcade
/// cabinet: wood surround, black bezel, backlit marquee strip on top,
/// control panel deck on the bottom. Exposes `screenRect`, the area where
/// the library grid is hosted.
@MainActor
final class CabinetBezelView: NSView {
    /// An interactive control painted on the control panel. The d-pad maps
    /// onto the gamepad d-pad actions; the scroll arrows page the game grid.
    enum PanelControl: Equatable, Hashable {
        /// d-pad press: `dx` horizontal, `dy` vertical (+1 = up), in gamepad
        /// convention.
        case dPad(dx: Int, dy: Int)
        /// Grid scroll arrow: -1 = up, +1 = down.
        case scroll(direction: Int)
        /// Round button next to the d-pad: selects/launches the current item.
        case select
        /// Swaps to the previous bezel panel (-1) or the next (+1).
        case swapPanel(direction: Int)
        /// The coin slot: drops a token in and adds a credit.
        case insertCoin
    }

    /// The title shown in the marquee.
    var marqueeText: String = "" {
        didSet { needsDisplay = true }
    }

    /// Optional cabinet artwork used as the surround. When set (the same
    /// fallback bezel MAME renders in-game), it replaces the painted wood
    /// frame so cabinet mode edges match the in-game look.
    var bezelImage: NSImage? {
        didSet { needsDisplay = true }
    }

    /// Fired when a painted panel control is clicked, with the event's
    /// timestamp for coalescing upstream. The window controller routes it
    /// like the physical equivalents and animates the press.
    var onPanelControl: ((PanelControl, TimeInterval) -> Void)?

    /// Fired when a docked controller choice is clicked. The point arrives
    /// in window coordinates, with the event's timestamp, for trigger
    /// coalescing upstream.
    var onSelectorPress: ((ControlChoice, NSPoint, TimeInterval) -> Void)?

    /// Which panel the bezel mounts. Swapping rebuilds the 3D panel scene.
    var panelKind: CabinetPanelKind = .controls {
        didSet {
            guard panelKind != oldValue else { return }
            panelScene.setKind(panelKind)
            needsDisplay = true
        }
    }

    /// The docked controller currently selected in the control-selector
    /// panel.
    var selectedChoice: ControlChoice? { panelScene.selectedChoice }

    /// Docked controllers the control-selector panel mounts, left to
    /// right. Replacing them rebuilds the panel when it is mounted.
    var controlChoices: [ControlChoice] {
        get { panelScene.choices }
        set {
            panelScene.setChoices(newValue)
            needsDisplay = true
        }
    }

    /// 3D rendering of the panel controls; mouse clicks route through it,
    /// gun hits through `panelControl(at:)`.
    private let panelScene: CabinetPanelSceneView

    init(frame frameRect: NSRect, propModels: SelectorPropModels) {
        panelScene = CabinetPanelSceneView(frame: .zero, propModels: propModels)
        super.init(frame: frameRect)
        // Layer-backed hierarchy so the Metal-backed panel scene composites
        // with the painted cabinet.
        wantsLayer = true
        addSubview(panelScene)
        panelScene.onControl = { [weak self] control, time in
            self?.onPanelControl?(control, time)
        }
        panelScene.onSelectorPress = { [weak self] choice, point, time in
            self?.onSelectorPress?(choice, point, time)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// A size change always schedules a layout pass: `layout()` is the
    /// only place the panel scene's frame and projection are synced.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        panelScene.frame = panelSceneFrame
        // Resolve the scene's projection synchronously so hit rects are
        // valid immediately after any layout pass.
        panelScene.needsLayout = true
        panelScene.layoutSubtreeIfNeeded()
        panelScene.updateProjection()
    }

    /// Cabinet band proportions, shared by `cabinetRects` and the window
    /// controller's constraints so drawing and layout cannot drift apart.
    static let sideFraction: CGFloat = 0.07
    static let marqueeFraction: CGFloat = 0.10
    static let panelFraction: CGFloat = 0.16

    /// Rects for the three cabinet bands, derived once from `bounds`.
    struct CabinetRects {
        let marquee: NSRect
        let panel: NSRect
        let screen: NSRect
    }

    var cabinetRects: CabinetRects {
        let marqueeHeight = bounds.height * Self.marqueeFraction
        let panelHeight = bounds.height * Self.panelFraction
        let sideWidth = bounds.width * Self.sideFraction
        let contentWidth = bounds.width - sideWidth * 2
        return CabinetRects(
            marquee: NSRect(x: sideWidth, y: bounds.height - marqueeHeight, width: contentWidth, height: marqueeHeight),
            panel: NSRect(x: sideWidth, y: 0, width: contentWidth, height: panelHeight),
            screen: NSRect(x: sideWidth, y: panelHeight, width: contentWidth, height: bounds.height - marqueeHeight - panelHeight)
        )
    }

    var screenRect: NSRect { cabinetRects.screen }

    /// Frame the 3D panel scene occupies: the panel band inset to the
    /// painted deck. `layout()` applies it; hit-test queries derive their
    /// rects from it without touching the scene.
    private var panelSceneFrame: NSRect {
        cabinetRects.panel.insetBy(dx: 10, dy: 8)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let bezelImage {
            bezelImage.draw(in: bounds)
        } else {
            drawWoodFrame(bounds)
        }
        let rects = cabinetRects
        drawMarquee(rects.marquee)
        drawControlPanel(rects.panel)
        drawScreenSurround(rects.screen)
    }

    // MARK: - Wood frame

    private func drawWoodFrame(_ rect: NSRect) {
        let wood = NSGradient(colors: [
            NSColor(calibratedRed: 0.20, green: 0.13, blue: 0.08, alpha: 1),
            NSColor(calibratedRed: 0.13, green: 0.08, blue: 0.05, alpha: 1),
            NSColor(calibratedRed: 0.09, green: 0.055, blue: 0.035, alpha: 1),
        ])!
        wood.draw(in: rect, angle: 90)

        // Subtle horizontal grain lines.
        NSColor(calibratedWhite: 0, alpha: 0.12).setStroke()
        let grain = NSBezierPath()
        grain.lineWidth = 1
        var y: CGFloat = 0
        while y < rect.height {
            y += 14
            grain.move(to: NSPoint(x: 0, y: y))
            grain.line(to: NSPoint(x: rect.width, y: y + 2))
        }
        grain.stroke()
    }

    // MARK: - Marquee

    private func drawMarquee(_ rect: NSRect) {
        // Recessed housing.
        let housing = NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 6), xRadius: 18, yRadius: 18)
        NSColor(calibratedWhite: 0.02, alpha: 1).setFill()
        housing.fill()

        // Backlit glow.
        let glowRect = rect.insetBy(dx: 16, dy: 12)
        let glow = NSGradient(colors: [
            NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.30, alpha: 0.9),
            NSColor(calibratedRed: 0.05, green: 0.09, blue: 0.18, alpha: 0.9),
        ])!
        glow.draw(in: NSBezierPath(roundedRect: glowRect, xRadius: 12, yRadius: 12), angle: -90)

        // Text with glow shadow.
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: min(rect.height * 0.5, 46), weight: .heavy),
            .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.86, blue: 0.55, alpha: 1),
            .shadow: {
                let shadow = NSShadow()
                shadow.shadowColor = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 0.7)
                shadow.shadowBlurRadius = 14
                return shadow
            }(),
        ]
        let text = marqueeText.isEmpty ? "OMNIEMU" : marqueeText.uppercased()
        let string = text as NSString
        let size = string.size(withAttributes: attrs)
        string.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
    }

    // MARK: - Screen surround

    private func drawScreenSurround(_ rect: NSRect) {
        // Black bezel around the tube.
        let bezel = NSBezierPath(roundedRect: rect.insetBy(dx: 10, dy: 10), xRadius: 28, yRadius: 28)
        let bezelGradient = NSGradient(colors: [
            NSColor(calibratedWhite: 0.045, alpha: 1),
            NSColor(calibratedWhite: 0.015, alpha: 1),
            NSColor(calibratedWhite: 0.06, alpha: 1),
        ])!
        bezelGradient.draw(in: bezel, angle: -90)

        // Inner edge highlight.
        let edge = NSBezierPath(roundedRect: rect.insetBy(dx: 14, dy: 14), xRadius: 22, yRadius: 22)
        edge.lineWidth = 1.5
        NSColor(calibratedWhite: 0.25, alpha: 0.6).setStroke()
        edge.stroke()

        // Tube area backing with vignette.
        let tubeRect = rect.insetBy(dx: 18, dy: 18)
        let tube = NSBezierPath(roundedRect: tubeRect, xRadius: 18, yRadius: 18)
        NSColor(calibratedWhite: 0.03, alpha: 1).setFill()
        tube.fill()

        let vignette = NSGradient(colors: [
            NSColor(calibratedWhite: 0, alpha: 0.0),
            NSColor(calibratedWhite: 0, alpha: 0.28),
        ])!
        let vignettePath = NSBezierPath(roundedRect: tubeRect.insetBy(dx: -40, dy: -40), xRadius: 26, yRadius: 26)
        vignettePath.append(NSBezierPath(roundedRect: tubeRect, xRadius: 18, yRadius: 18))
        vignettePath.windingRule = .evenOdd
        vignette.draw(in: vignettePath, angle: 90)
    }

    // MARK: - Control panel

    /// Returns the panel control under `point` in this view's coordinates.
    /// Read-only: the rects are projected analytically from the panel
    /// rect derived from `bounds` (the same rect `layout()` gives the
    /// scene), so the answer matches where the 3D buttons render without
    /// touching the scene's frame.
    func panelControl(at point: NSPoint) -> PanelControl? {
        let rect = panelSceneFrame
        // The projected rects live in the scene's local (zero-origin)
        // coordinates, so convert the bezel point and rect together.
        let local = NSPoint(x: point.x - rect.minX, y: point.y - rect.minY)
        let localRect = NSRect(x: 0, y: 0, width: rect.width, height: rect.height)
        return panelScene.control(at: local, in: localRect)
    }

    /// True when the point is inside the painted control panel deck, where
    /// only panel controls may respond — grid/game hits are suppressed
    /// there so stray shots cannot launch games.
    func isPanelPoint(_ point: NSPoint) -> Bool {
        cabinetRects.panel.contains(point)
    }

    /// The docked controller under the point in the control-selector panel,
    /// using the scene's own projection so hits match the render.
    /// Read-only, like `panelControl(at:)`.
    func selectorHit(at point: NSPoint) -> ControlChoice? {
        guard panelKind == .controlSelector else { return nil }
        let rect = panelSceneFrame
        let local = NSPoint(x: point.x - rect.minX, y: point.y - rect.minY)
        let localRect = NSRect(x: 0, y: 0, width: rect.width, height: rect.height)
        return panelScene.selectorHit(at: local, in: localRect)
    }

    /// Selects or deselects a docked controller (lift + glow animation).
    func setSelected(_ choice: ControlChoice?) {
        panelScene.setSelected(choice)
    }

    /// Presses a docked controller so gun shots (which deliver no mouse
    /// events) still read visually.
    func flash(_ choice: ControlChoice) {
        panelScene.flash(choice)
    }

    /// Tosses a token into the coin slot; the counter reaches `credits`
    /// when it lands. A no-op while the mounted panel has no coin slot.
    func insertCoin(showingCredits credits: Int) {
        panelScene.insertCoin(showingCredits: credits)
    }

    /// Shows `credits` on the coin counter right away.
    func setCredits(_ credits: Int) {
        panelScene.setCredits(credits)
    }

    /// Presses the 3D button. The window controller calls it once per
    /// accepted press, whether a click or a gun shot delivered it.
    func flashControl(_ control: PanelControl) {
        panelScene.press(control)
    }

    /// Paints the flat deck backdrop behind the 3D scene. The scene draws
    /// the tilted deck slab, controls, labels, and coin slot over it.
    private func drawControlPanel(_ rect: NSRect) {
        let deck = NSGradient(colors: [
            NSColor(calibratedRed: 0.10, green: 0.07, blue: 0.05, alpha: 1),
            NSColor(calibratedRed: 0.16, green: 0.11, blue: 0.07, alpha: 1),
            NSColor(calibratedRed: 0.09, green: 0.06, blue: 0.04, alpha: 1),
        ])!
        deck.draw(in: NSBezierPath(roundedRect: rect.insetBy(dx: 10, dy: 8), xRadius: 22, yRadius: 22), angle: -90)
    }
}
