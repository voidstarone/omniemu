import AppKit
import SceneKit

/// 3D control panel scene rendered over the bezel's painted deck. Which
/// furniture it mounts depends on `kind`:
///
/// - `.controls`: a d-pad and up/down scroll arrows as physical buttons on
///   a deck slab tilted up toward the viewer, like a real cabinet.
/// - `.controlSelector`: a light gun, fight stick, and gamepad docked in
///   deck slots; pressing one filters the grid to that controller's games,
///   pressing it again clears the filter.
///
/// A press depresses the control (or slides and lights the gun) with a
/// glow flash. Input hit testing lives in this view; gun hits route
/// through the bezel's shared rects.
///
/// Geometry is authored against a reference panel height of 115 points
/// (a 720p window) and scaled with the panel, so proportions match
/// `CabinetBezelView.panelControlRects` at every size.
@MainActor
final class CabinetPanelSceneView: SCNView {
    /// Panel height the geometry constants are authored for.
    static let referencePanelHeight: CGFloat = 115
    private static let fieldOfView: CGFloat = 40
    /// How steeply the viewer looks down at the deck, like standing at a
    /// real cabinet.
    private static let tiltAngleRadians: CGFloat = 2 * .pi / 180
    /// How far the deck surface tilts up toward the viewer. The deck group
    /// rotates this much about the X axis (top edge up and away, normal
    /// tilted up at the camera), so the panel reads as a real sloped deck.
    private static let panelTiltRadians: CGFloat = 30 * .pi / 180
    /// Deck overhang past the scene edges in reference units. The tilt
    /// foreshortens the slab, so it must overshoot to still cover the
    /// painted deck behind it.
    private static let deckOvershoot: CGFloat = 45

    /// Geometry fractions, shared by scene construction and projection so
    /// hit rects always match the rendered buttons.
    private static let armLengthFraction: CGFloat = 0.26
    private static let armWidthFraction: CGFloat = 0.23
    private static let gapFraction: CGFloat = 0.05
    private static let arrowWidthFraction: CGFloat = 0.31
    private static let arrowHeightFraction: CGFloat = 0.26
    private static let arrowGapFraction: CGFloat = 0.035
    private static let dPadXFraction: CGFloat = 0.28
    private static let arrowXFraction: CGFloat = 0.72
    private static let selectXFraction: CGFloat = 0.40
    /// Radius of the round select button, in reference units.
    private static let selectRadius: CGFloat = 15
    /// Panel-swap chevrons on the right end of the deck, present on every
    /// panel kind. Fractions from the left edge.
    private static let swapPrevXFraction: CGFloat = 0.82
    private static let swapNextXFraction: CGFloat = 0.90
    private static let swapWidth: CGFloat = 20
    private static let swapHeight: CGFloat = 16

    /// Control-selector geometry, in reference units unless noted.
    /// Center x of each docked controller as a fraction of the panel width
    /// from the left edge. The swap chevrons own the right end of the deck,
    /// so the slots stop short of them.
    private static let choiceXFractions: [ControlChoice: CGFloat] = [
        .lightGun: 0.18,
        .fightStick: 0.46,
        .gamepad: 0.67,
    ]
    /// The shipped model is ~0.25 units long; this puts the visible grip
    /// end at roughly half the panel height.
    private static let gunScale: CGFloat = 300
    /// Holster lean: the gun stands roughly perpendicular to the deck with
    /// its grip tipped up-screen toward the viewer and the muzzle sunk
    /// forward-down into the hole, like an arcade gun holster.
    private static let gunLeanRadians: CGFloat = 15 * .pi / 180
    /// Gun node position on the deck (deck-local).
    private static let gunCenterY: CGFloat = 5
    private static let gunCenterZ: CGFloat = -6
    /// Gun bounding box in deck reference units, model bbox scaled and
    /// aimed muzzle-down: thickness across deck x, width across deck y,
    /// length along the (leaning) gun axis.
    private static let gunHalfThick: CGFloat = 5.2
    private static let gunHalfWidth: CGFloat = 25.7
    private static let gunHalfLength: CGFloat = 37.1
    /// Hole trim on the deck surface around where the muzzle enters it.
    private static let gunSlotWidth: CGFloat = 18
    private static let gunSlotHeight: CGFloat = 56
    /// Prop rest heights above the deck (deck-local z): the fight stick's
    /// base sits on the slab top, the gamepad body lies on it. Selected
    /// props lift by `selectionLift`.
    private static let fightStickRestZ: CGFloat = -11
    private static let gamepadRestZ: CGFloat = -12
    private static let selectionLift: CGFloat = 6
    /// Hit rect half extents (reference units) for the primitive props.
    private static let fightStickHitHalfWidth: CGFloat = 24
    private static let fightStickHitHalfHeight: CGFloat = 46
    private static let gamepadHitHalfWidth: CGFloat = 32
    private static let gamepadHitHalfHeight: CGFloat = 24

    /// Fired on a mouse press over a control.
    var onControl: ((CabinetBezelView.PanelControl) -> Void)?
    /// Fired when a docked controller choice is pressed (mouse click or gun
    /// trigger). The point arrives in window coordinates so the owner can
    /// coalesce the duplicate triggers one press produces.
    var onSelectorPress: ((ControlChoice, NSPoint) -> Void)?

    /// Panel furniture currently mounted.
    private(set) var kind: CabinetPanelKind = .controls
    /// The docked controller currently selected (glow + lift).
    private(set) var selectedChoice: ControlChoice?

    private let root = SCNNode()
    private let cameraNode = SCNNode()
    /// Group holding the deck slab and every control; rotated so the deck
    /// tilts up toward the viewer. Children live in deck-local coordinates
    /// (z = 0 is the deck plane, +z toward the viewer).
    private let deckNode = SCNNode()
    private let dpadNode = SCNNode()
    private let arrowsNode = SCNNode()
    private let selectNode = SCNNode()
    private let swapPrevNode = SCNNode()
    private let swapNextNode = SCNNode()
    /// Deck slab geometry, resized on layout to span the panel.
    private var deckSlab: SCNBox?
    private var p1Label: SCNNode?
    private var p2Label: SCNNode?
    private var gunSlotNode: SCNNode?
    private var gunSlotLabel: SCNNode?
    /// Docked controller props keyed by choice. The gun parses the shipped
    /// OBJ; the fight stick and gamepad are built from primitives.
    private var propContainers: [ControlChoice: SCNNode] = [:]
    /// Glow-able materials per prop, for selection and press flashes.
    private var propMaterials: [ControlChoice: [SCNMaterial]] = [:]
    /// Labels under the non-gun props ("FIGHT STICK", "GAMEPAD").
    private var selectorLabels: [ControlChoice: SCNNode] = [:]
    /// Loaded once and re-parented on every selector mount. Loading parses
    /// the shipped OBJ, so the first mount pays a short one-time hitch.
    private static let sharedGunNode: SCNNode? = loadGunNode()
    private var nodes: [CabinetBezelView.PanelControl: SCNNode] = [:]
    private var materials: [CabinetBezelView.PanelControl: SCNMaterial] = [:]
    private var restPositions: [CabinetBezelView.PanelControl: SCNVector3] = [:]
    private var pressTasks: [CabinetBezelView.PanelControl: Task<Void, Never>] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect, options: nil)
        buildScene()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    // MARK: - Panel swapping

    /// Mounts the furniture for `newKind`, rebuilding the deck contents.
    func setKind(_ newKind: CabinetPanelKind) {
        guard newKind != kind else { return }
        kind = newKind
        selectedChoice = nil
        propContainers = [:]
        propMaterials = [:]
        selectorLabels = [:]
        rebuildPanel()
    }

    /// Receives mouse events only over a control or a docked controller;
    /// elsewhere clicks fall through to the bezel. The point arrives in the
    /// superview's coordinates, so convert before testing the local rects.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if kind == .controlSelector, selectorHit(at: local, in: bounds) != nil { return self }
        if control(at: local, in: bounds) != nil { return self }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if kind == .controlSelector, let choice = selectorHit(at: point, in: bounds) {
            onSelectorPress?(choice, event.locationInWindow)
            return
        }
        guard let control = control(at: point, in: bounds) else { return }
        press(control)
        onControl?(control)
    }

    override func layout() {
        super.layout()
        updateProjection()
    }

    // MARK: - Hit rects (shared with the bezel)

    /// The button's front-face rect in local reference units, z = 0.
    static func localRect(for control: CabinetBezelView.PanelControl) -> NSRect {
        let armLength = referencePanelHeight * armLengthFraction
        let armWidth = referencePanelHeight * armWidthFraction
        let gap = referencePanelHeight * gapFraction
        let arrowWidth = referencePanelHeight * arrowWidthFraction
        let arrowHeight = referencePanelHeight * arrowHeightFraction
        let arrowGap = referencePanelHeight * arrowGapFraction

        switch control {
        case .dPad(let dx, let dy):
            switch (dx, dy) {
            case (0, 1): return NSRect(x: -armWidth / 2, y: gap, width: armWidth, height: armLength)
            case (0, -1): return NSRect(x: -armWidth / 2, y: -gap - armLength, width: armWidth, height: armLength)
            case (-1, 0): return NSRect(x: -gap - armLength, y: -armWidth / 2, width: armLength, height: armWidth)
            default: return NSRect(x: gap, y: -armWidth / 2, width: armLength, height: armWidth)
            }
        case .scroll(let direction):
            let y = direction > 0 ? -arrowGap - arrowHeight : arrowGap
            return NSRect(x: -arrowWidth / 2, y: y, width: arrowWidth, height: arrowHeight)
        case .select:
            return NSRect(x: -selectRadius, y: -selectRadius, width: selectRadius * 2, height: selectRadius * 2)
        case .swapPanel:
            return NSRect(x: -swapWidth / 2, y: -swapHeight / 2, width: swapWidth, height: swapHeight)
        }
    }

    /// Extra slack around each projected rect. The renderer's exact pixel
    /// placement can drift a few points from `projectPoint`; generous
    /// targets keep the buttons reliably shootable.
    private static let hitPadding: CGFloat = 20

    /// Rotates a deck-local point (reference units) by the deck tilt about
    /// the X axis, into scene world coordinates. Mirrors the rotation
    /// `buildScene` applies to `deckNode`.
    private static func tilted(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let c = Float(cos(panelTiltRadians))
        let s = Float(sin(panelTiltRadians))
        // Rx(-panelTilt): far deck edge up and away, normal up at the camera.
        return SIMD3<Float>(point.x, point.y * c + point.z * s, -point.y * s + point.z * c)
    }

    /// Rotates a deck-plane point (z = 0 in deck-local reference units) by
    /// the deck tilt, into scene world coordinates.
    private static func deckPoint(x: CGFloat, y: CGFloat) -> SIMD3<Float> {
        tilted(SIMD3<Float>(Float(x), Float(y), 0))
    }

    /// Camera geometry for `rect`, matching `updateProjection`. Shared by
    /// the button and gun hit rects so they track the renderer exactly.
    private struct Projection {
        let camera: SIMD3<Float>
        let forward: SIMD3<Float>
        let right: SIMD3<Float>
        let up: SIMD3<Float>
        let focal: Float
        let center: NSPoint

        func point(forWorld world: SIMD3<Float>) -> NSPoint? {
            let view = world - camera
            let depth = simd_dot(view, forward)
            guard depth > 0.01 else { return nil }
            return NSPoint(
                x: center.x + CGFloat(simd_dot(view, right) / depth * focal),
                y: center.y + CGFloat(simd_dot(view, up) / depth * focal)
            )
        }
    }

    private static func makeProjection(rect: NSRect) -> Projection {
        let fovHalf = fieldOfView * .pi / 360
        let distance = (rect.height / 2) * cos(tiltAngleRadians) / tan(fovHalf)
        let camera = SIMD3<Float>(0, Float(distance * tan(tiltAngleRadians)), Float(distance))
        let forward = simd_normalize(SIMD3<Float>(0, 0, 0) - camera)
        let right = SIMD3<Float>(1, 0, 0)
        let up = simd_cross(right, forward)
        let focal = (rect.height / 2) / tan(fovHalf)
        return Projection(
            camera: camera,
            forward: forward,
            right: right,
            up: up,
            focal: Float(focal),
            center: NSPoint(x: rect.midX, y: rect.midY)
        )
    }

    /// Hit rects for `rect` (the panel inset rect, the same frame the scene
    /// occupies), projected through the same tilted deck and camera
    /// `updateProjection` configures. Analytic — valid before the first
    /// render, unlike `projectPoint` — and padded with `hitPadding` to
    /// absorb the renderer's sub-pixel placement drift. The panel-swap
    /// chevrons are present on every panel kind; the rest only when the
    /// mounted panel has buttons.
    func projectedRects(in rect: NSRect) -> [CabinetBezelView.PanelControl: NSRect] {
        let scale = rect.height / Self.referencePanelHeight
        let projection = Self.makeProjection(rect: rect)

        var groupX: [CabinetBezelView.PanelControl: CGFloat] = [
            .swapPanel(direction: -1): (Self.swapPrevXFraction - 0.5) * rect.width,
            .swapPanel(direction: 1): (Self.swapNextXFraction - 0.5) * rect.width,
        ]
        if kind == .controls {
            groupX[.dPad(dx: 0, dy: 1)] = -(0.5 - Self.dPadXFraction) * rect.width
            groupX[.dPad(dx: 0, dy: -1)] = -(0.5 - Self.dPadXFraction) * rect.width
            groupX[.dPad(dx: -1, dy: 0)] = -(0.5 - Self.dPadXFraction) * rect.width
            groupX[.dPad(dx: 1, dy: 0)] = -(0.5 - Self.dPadXFraction) * rect.width
            groupX[.scroll(direction: -1)] = (Self.arrowXFraction - 0.5) * rect.width
            groupX[.scroll(direction: 1)] = (Self.arrowXFraction - 0.5) * rect.width
            groupX[.select] = -(0.5 - Self.selectXFraction) * rect.width
        }

        var result: [CabinetBezelView.PanelControl: NSRect] = [:]
        for (control, offsetX) in groupX {
            let local = Self.localRect(for: control)
            var minX = CGFloat.greatestFiniteMagnitude
            var maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude
            var maxY = -CGFloat.greatestFiniteMagnitude
            for corner in [NSPoint(x: local.minX, y: local.minY),
                           NSPoint(x: local.minX, y: local.maxY),
                           NSPoint(x: local.maxX, y: local.minY),
                           NSPoint(x: local.maxX, y: local.maxY)] {
                let world = Self.deckPoint(x: corner.x * scale + offsetX, y: corner.y * scale)
                guard let screen = projection.point(forWorld: world) else { continue }
                minX = min(minX, screen.x)
                maxX = max(maxX, screen.x)
                minY = min(minY, screen.y)
                maxY = max(maxY, screen.y)
            }
            result[control] = NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -Self.hitPadding, dy: -Self.hitPadding)
        }
        return result
    }

    /// The gun's screen-space hit rect for `rect`, projected through the
    /// gun's slot lean and the deck tilt. Padded like the button rects.
    /// A docked controller's screen-space hit rect for `rect`, projected
    /// through the deck tilt (and the gun's slot lean). Padded like the
    /// button rects. The primitive props lie flat on the deck, so their
    /// deck-plane corners project directly.
    func selectorRect(for choice: ControlChoice, in rect: NSRect) -> NSRect {
        let scale = rect.height / Self.referencePanelHeight
        let projection = Self.makeProjection(rect: rect)
        let centerX = Self.choiceCenterX(choice, width: rect.width, scale: scale)

        var corners: [SIMD3<Float>] = []
        switch choice {
        case .lightGun:
            let sinLean = CGFloat(sin(Self.gunLeanRadians))
            let cosLean = CGFloat(cos(Self.gunLeanRadians))
            for sx in [-1, 1] as [CGFloat] {
                for sy in [-1, 1] as [CGFloat] {
                    for sz in [-1, 1] as [CGFloat] {
                        // Gun-local corner, then the holster lean about the
                        // deck's horizontal axis (grip tips up-screen), then
                        // onto the deck.
                        let x = sx * Self.gunHalfThick
                        let y = sy * Self.gunHalfWidth + sz * Self.gunHalfLength * sinLean
                        let z = sz * Self.gunHalfLength * cosLean
                        let deck = SIMD3<Float>(
                            Float((x + centerX) * scale),
                            Float((y + Self.gunCenterY) * scale),
                            Float((z + Self.gunCenterZ) * scale)
                        )
                        corners.append(Self.tilted(deck))
                    }
                }
            }
        case .fightStick:
            corners = Self.deckCorners(
                centerX: centerX,
                halfWidth: Self.fightStickHitHalfWidth,
                halfHeight: Self.fightStickHitHalfHeight,
                scale: scale
            )
        case .gamepad:
            corners = Self.deckCorners(
                centerX: centerX,
                halfWidth: Self.gamepadHitHalfWidth,
                halfHeight: Self.gamepadHitHalfHeight,
                scale: scale
            )
        }

        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for corner in corners {
            guard let screen = projection.point(forWorld: corner) else { continue }
            minX = min(minX, screen.x)
            maxX = max(maxX, screen.x)
            minY = min(minY, screen.y)
            maxY = max(maxY, screen.y)
        }
        return NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -Self.hitPadding, dy: -Self.hitPadding)
    }

    /// The four deck-plane corners of a flat prop's hit rect, tilted like
    /// the deck.
    private static func deckCorners(
        centerX: CGFloat,
        halfWidth: CGFloat,
        halfHeight: CGFloat,
        scale: CGFloat
    ) -> [SIMD3<Float>] {
        [
            NSPoint(x: -halfWidth, y: -halfHeight),
            NSPoint(x: -halfWidth, y: halfHeight),
            NSPoint(x: halfWidth, y: -halfHeight),
            NSPoint(x: halfWidth, y: halfHeight),
        ].map { corner in
            deckPoint(x: (centerX + corner.x) * scale, y: corner.y * scale)
        }
    }

    /// The docked controller under `point` in `rect`'s coordinates.
    func selectorHit(at point: NSPoint, in rect: NSRect) -> ControlChoice? {
        for choice in ControlChoice.allCases {
            if selectorRect(for: choice, in: rect).contains(point) {
                return choice
            }
        }
        return nil
    }

    /// Returns the control under `point` in `rect`'s coordinates. When the
    /// padded rects overlap, the control whose center is nearest wins.
    func control(at point: NSPoint, in rect: NSRect) -> CabinetBezelView.PanelControl? {
        var best: (control: CabinetBezelView.PanelControl, distance: CGFloat)?
        for (control, controlRect) in projectedRects(in: rect) where controlRect.contains(point) {
            let dx = point.x - controlRect.midX
            let dy = point.y - controlRect.midY
            let distance = dx * dx + dy * dy
            if best == nil || distance < best!.distance {
                best = (control, distance)
            }
        }
        return best?.control
    }

    // MARK: - Scene construction

    private func buildScene() {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear
        self.scene = scene
        backgroundColor = .clear
        isPlaying = true
        rendersContinuously = true
        preferredFramesPerSecond = 60
        autoenablesDefaultLighting = true

        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = Self.fieldOfView
        cameraNode.camera?.zNear = 1
        cameraNode.camera?.zFar = 1000
        cameraNode.position = SCNVector3(0, 0, 160)
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode

        scene.rootNode.addChildNode(root)

        // Deck slab the controls rest on, tilted up toward the viewer.
        deckNode.eulerAngles = SCNVector3(-Self.panelTiltRadians, 0, 0)
        root.addChildNode(deckNode)

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 500
        ambient.light?.color = NSColor(calibratedRed: 0.55, green: 0.5, blue: 0.45, alpha: 1)
        root.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .omni
        key.light?.intensity = 1100
        key.position = SCNVector3(0, 60, 140)
        root.addChildNode(key)

        rebuildPanel()
    }

    /// Tears down the deck furniture and rebuilds it for the current kind.
    private func rebuildPanel() {
        for child in deckNode.childNodes {
            child.removeFromParentNode()
        }
        deckSlab = nil
        p1Label = nil
        p2Label = nil
        gunSlotNode = nil
        gunSlotLabel = nil
        selectorLabels = [:]

        buildDeckSlab()
        buildPanelSwitchers()
        switch kind {
        case .controls:
            buildDPad()
            buildArrows()
            buildSelect()
            buildPlayerLabels()
            buildCoinSlot()
        case .controlSelector:
            buildControlSelector()
        }
        updateProjection()
    }

    private func buildDeckSlab() {
        let slab = SCNBox(width: 1, height: Self.referencePanelHeight + 2 * Self.deckOvershoot, length: 6, chamferRadius: 18)
        slab.materials = [plateMaterial()]
        let slabNode = SCNNode(geometry: slab)
        // Top face at deck-local z = -14, flush with the bottoms of the
        // control wells.
        slabNode.position = SCNVector3(0, 0, -17)
        deckNode.addChildNode(slabNode)
        deckSlab = slab
    }

    /// Painted-style P1/P2 labels on the deck itself so they tilt with it.
    private func buildPlayerLabels() {
        p1Label = labelNode("P1", size: 11, color: NSColor(calibratedWhite: 0.45, alpha: 1), weight: .bold)
        p1Label?.position = SCNVector3(0, -42, -13.6)
        deckNode.addChildNode(p1Label!)
        p2Label = labelNode("P2", size: 11, color: NSColor(calibratedWhite: 0.45, alpha: 1), weight: .bold)
        p2Label?.position = SCNVector3(0, -42, -13.6)
        deckNode.addChildNode(p2Label!)
    }

    /// Center coin slot strip, painted-style on the deck.
    private func buildCoinSlot() {
        let strip = SCNNode(geometry: SCNBox(width: 160, height: 32, length: 1.5, chamferRadius: 3))
        strip.geometry?.materials = [SCNMaterial()]
        strip.geometry?.firstMaterial?.diffuse.contents = NSColor(calibratedWhite: 0.05, alpha: 0.9)
        strip.position = SCNVector3(0, 0, -13.25)
        deckNode.addChildNode(strip)
        let coinLabel = labelNode("INSERT COIN", size: 12, color: NSColor(calibratedWhite: 0.55, alpha: 1), weight: .semibold)
        coinLabel.position = SCNVector3(0, 0, -12.4)
        deckNode.addChildNode(coinLabel)
    }

    // MARK: - Control selector (light gun, fight stick, gamepad)

    private func buildControlSelector() {
        // Hole trim on the deck where the gun's muzzle enters it.
        let slot = SCNNode(geometry: SCNBox(width: Self.gunSlotWidth, height: Self.gunSlotHeight, length: 1.5, chamferRadius: 5))
        slot.geometry?.materials = [wellMaterial()]
        slot.position = SCNVector3(0, 3, -13.3)
        deckNode.addChildNode(slot)
        gunSlotNode = slot

        let gunLabel = labelNode("LIGHT GUN", size: 12, color: NSColor(calibratedWhite: 0.5, alpha: 1), weight: .semibold)
        gunLabel.position = SCNVector3(0, -38, -13.6)
        deckNode.addChildNode(gunLabel)
        gunSlotLabel = gunLabel

        for choice in [ControlChoice.fightStick, .gamepad] {
            let label = labelNode(choice.title.uppercased(), size: 12, color: NSColor(calibratedWhite: 0.5, alpha: 1), weight: .semibold)
            label.position = SCNVector3(0, -38, -13.6)
            deckNode.addChildNode(label)
            selectorLabels[choice] = label
        }

        if let gun = Self.sharedGunNode {
            attachProp(.lightGun, gun)
        }
        let (stick, stickMaterials) = Self.fightStickProp()
        attachProp(.fightStick, stick, materials: stickMaterials)
        let (pad, padMaterials) = Self.gamepadProp()
        attachProp(.gamepad, pad, materials: padMaterials)
    }

    /// Parses the shipped OBJ and wraps it for the holster hole: the axis
    /// node turns the model (which ships lying in the XY plane, muzzle at
    /// +X) muzzle-down, so the grip end points out of the deck toward the
    /// viewer; the lean node tips the grip up-screen against the panel,
    /// like a gun docked in an arcade holster.
    private static func loadGunNode() -> SCNNode? {
        guard let url = Bundle.main.url(forResource: "gun", withExtension: "obj"),
              let scene = try? SCNScene(url: url, options: nil),
              let mesh = scene.rootNode.childNodes.first(where: { $0.geometry != nil }) else {
            return nil
        }
        let container = SCNNode()
        container.scale = SCNVector3(gunScale, gunScale, gunScale)
        let lean = SCNNode()
        lean.eulerAngles = SCNVector3(-gunLeanRadians, 0, 0)
        let axis = SCNNode()
        axis.eulerAngles = SCNVector3(0, CGFloat.pi / 2, 0)
        axis.addChildNode(mesh)
        lean.addChildNode(axis)
        container.addChildNode(lean)
        mesh.geometry?.materials.forEach { $0.isDoubleSided = true }
        return container
    }

    /// Mounts a docked controller prop on the deck and glows it when
    /// selected. The gun's OBJ materials come from its meshes; primitive
    /// props pass their materials explicitly.
    private func attachProp(_ choice: ControlChoice, _ container: SCNNode, materials: [SCNMaterial]? = nil) {
        let glowMaterials = materials ?? container.childNodes
            .flatMap { $0.childNodes }
            .flatMap { $0.geometry?.materials ?? [] }
        propContainers[choice] = container
        propMaterials[choice] = glowMaterials
        deckNode.addChildNode(container)
        updateProjection()
        restorePropPose(choice, animated: false)
    }

    /// Primitive fight stick: dark base plate, silver shaft, red ball top.
    private static func fightStickProp() -> (SCNNode, [SCNMaterial]) {
        let container = SCNNode()

        let baseGeometry = SCNBox(width: 40, height: 40, length: 6, chamferRadius: 4)
        let baseMaterial = SCNMaterial()
        baseMaterial.diffuse.contents = NSColor(calibratedRed: 0.14, green: 0.11, blue: 0.08, alpha: 1)
        baseMaterial.specular.contents = NSColor(calibratedWhite: 0.25, alpha: 1)
        let base = SCNNode(geometry: baseGeometry)
        base.geometry?.materials = [baseMaterial]
        base.position = SCNVector3(0, 0, 0)
        container.addChildNode(base)

        let shaftMaterial = SCNMaterial()
        shaftMaterial.diffuse.contents = NSColor(calibratedWhite: 0.75, alpha: 1)
        shaftMaterial.specular.contents = NSColor(calibratedWhite: 0.9, alpha: 1)
        shaftMaterial.emission.contents = Self.gunGlowColor
        shaftMaterial.emission.intensity = 0
        let shaft = SCNNode(geometry: SCNCylinder(radius: 2.5, height: 22))
        shaft.geometry?.materials = [shaftMaterial]
        // Cylinders ship with their axis along Y; the stick must rise
        // along the deck normal (Z), so tip it over about X.
        shaft.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        shaft.position = SCNVector3(0, 0, 3 + 11)
        container.addChildNode(shaft)

        let ballMaterial = SCNMaterial()
        ballMaterial.diffuse.contents = NSColor(calibratedRed: 0.85, green: 0.1, blue: 0.1, alpha: 1)
        ballMaterial.specular.contents = NSColor(calibratedWhite: 0.6, alpha: 1)
        ballMaterial.emission.contents = Self.gunGlowColor
        ballMaterial.emission.intensity = 0
        let ball = SCNNode(geometry: SCNSphere(radius: 6))
        ball.geometry?.materials = [ballMaterial]
        ball.position = SCNVector3(0, 0, 3 + 11 + 11 + 4)
        container.addChildNode(ball)

        return (container, [baseMaterial, shaftMaterial, ballMaterial])
    }

    /// Primitive gamepad: rounded body, crossed d-pad, two face buttons.
    private static func gamepadProp() -> (SCNNode, [SCNMaterial]) {
        let container = SCNNode()

        let bodyMaterial = SCNMaterial()
        bodyMaterial.diffuse.contents = NSColor(calibratedWhite: 0.22, alpha: 1)
        bodyMaterial.specular.contents = NSColor(calibratedWhite: 0.4, alpha: 1)
        bodyMaterial.emission.contents = Self.gunGlowColor
        bodyMaterial.emission.intensity = 0
        let body = SCNNode(geometry: SCNBox(width: 56, height: 24, length: 5, chamferRadius: 8))
        body.geometry?.materials = [bodyMaterial]
        body.position = SCNVector3(0, 0, 0)
        container.addChildNode(body)

        let accentMaterial = SCNMaterial()
        accentMaterial.diffuse.contents = NSColor(calibratedWhite: 0.1, alpha: 1)
        accentMaterial.specular.contents = NSColor(calibratedWhite: 0.2, alpha: 1)
        accentMaterial.emission.contents = Self.gunGlowColor
        accentMaterial.emission.intensity = 0

        let padArm1 = SCNNode(geometry: SCNBox(width: 3.5, height: 13, length: 1.5, chamferRadius: 1))
        padArm1.geometry?.materials = [accentMaterial]
        padArm1.position = SCNVector3(-16, 0, 2.5)
        container.addChildNode(padArm1)
        let padArm2 = SCNNode(geometry: SCNBox(width: 13, height: 3.5, length: 1.5, chamferRadius: 1))
        padArm2.geometry?.materials = [accentMaterial]
        padArm2.position = SCNVector3(-16, 0, 2.5)
        container.addChildNode(padArm2)

        let button1 = SCNNode(geometry: SCNCylinder(radius: 2.5, height: 1.5))
        button1.geometry?.materials = [accentMaterial]
        button1.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        button1.position = SCNVector3(14, 6, 2.5)
        container.addChildNode(button1)
        let button2 = SCNNode(geometry: SCNCylinder(radius: 2.5, height: 1.5))
        button2.geometry?.materials = [accentMaterial]
        button2.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        button2.position = SCNVector3(14, -6, 2.5)
        container.addChildNode(button2)

        return (container, [bodyMaterial, accentMaterial])
    }

    /// Selects or deselects a docked controller: the prop lifts toward the
    /// viewer (or slides out of its slot, for the gun) and glows.
    func setSelected(_ choice: ControlChoice?) {
        guard choice != selectedChoice else { return }
        let previous = selectedChoice
        selectedChoice = choice
        if let previous {
            restorePropPose(previous, animated: true)
        }
        if let choice {
            restorePropPose(choice, animated: true)
        }
    }

    /// Brief press feedback: dips the prop and flashes its glow, then
    /// returns it to its current selection pose.
    func flash(_ choice: ControlChoice) {
        guard let container = propContainers[choice], let materials = propMaterials[choice] else { return }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.06
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        container.position = SCNVector3(
            container.position.x,
            container.position.y - 1,
            container.position.z - 2
        )
        for material in materials {
            material.emission.contents = Self.gunGlowColor
            material.emission.intensity = 2.2
        }
        SCNTransaction.commit()

        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 70_000_000)
            guard let self, !Task.isCancelled else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.2
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            self.restorePropPose(choice, animated: false)
            SCNTransaction.commit()
        }
    }

    private static let gunGlowColor = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1)

    /// Puts a prop at its selection pose. Animated inside an existing
    /// `SCNTransaction` when `animated`; immediate otherwise.
    private func restorePropPose(_ choice: ControlChoice, animated: Bool) {
        guard let container = propContainers[choice] else { return }
        if animated {
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.18
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        let x = container.position.x
        let isSelected = selectedChoice == choice
        switch choice {
        case .lightGun:
            container.position = isSelected
                ? SCNVector3(x, Self.gunCenterY + 1, Self.gunCenterZ + 4)
                : SCNVector3(x, Self.gunCenterY, Self.gunCenterZ)
        case .fightStick:
            container.position = SCNVector3(x, 0, Self.fightStickRestZ + (isSelected ? Self.selectionLift : 0))
        case .gamepad:
            container.position = SCNVector3(x, 0, Self.gamepadRestZ + (isSelected ? Self.selectionLift : 0))
        }
        for material in propMaterials[choice] ?? [] {
            material.emission.contents = Self.gunGlowColor
            material.emission.intensity = isSelected ? 1.1 : 0
        }
        if animated {
            SCNTransaction.commit()
        }
    }

    // MARK: - Controls furniture

    private func buildDPad() {
        deckNode.addChildNode(dpadNode)

        let armLength = Self.referencePanelHeight * Self.armLengthFraction
        let armWidth = Self.referencePanelHeight * Self.armWidthFraction
        let gap = Self.referencePanelHeight * Self.gapFraction
        let depth: CGFloat = 9
        let offset = gap + armLength / 2

        let arms: [CabinetBezelView.PanelControl: SCNVector3] = [
            .dPad(dx: 0, dy: 1): SCNVector3(0, offset, 0),
            .dPad(dx: 0, dy: -1): SCNVector3(0, -offset, 0),
            .dPad(dx: -1, dy: 0): SCNVector3(-offset, 0, 0),
            .dPad(dx: 1, dy: 0): SCNVector3(offset, 0, 0),
        ]
        for (control, position) in arms {
            // Dark socket well the button sits in, recessed into the deck.
            dpadNode.addChildNode(well(for: control, position: position))
            let material = buttonMaterial()
            let node = SCNNode(geometry: SCNBox(width: armWidth, height: armLength, length: depth, chamferRadius: 5))
            node.geometry?.materials = [material]
            node.position = position
            dpadNode.addChildNode(node)
            register(control, node: node, material: material, rest: position)
        }

        // Hub socket.
        let hubWell = SCNNode(geometry: SCNCylinder(radius: 11, height: 10))
        hubWell.geometry?.materials = [wellMaterial()]
        hubWell.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        hubWell.position = SCNVector3(0, 0, -9)
        dpadNode.addChildNode(hubWell)

        let hub = SCNNode(geometry: SCNSphere(radius: 7))
        hub.geometry?.materials = [plateMaterial()]
        // Sits on the hub socket's top face instead of floating above it.
        hub.position = SCNVector3(0, 0, 3)
        dpadNode.addChildNode(hub)
    }

    private func buildArrows() {
        deckNode.addChildNode(arrowsNode)

        let arrowWidth = Self.referencePanelHeight * Self.arrowWidthFraction
        let arrowHeight = Self.referencePanelHeight * Self.arrowHeightFraction
        let gap = Self.referencePanelHeight * Self.arrowGapFraction
        let depth: CGFloat = 9

        for direction in [-1, 1] {
            let path = NSBezierPath()
            if direction > 0 { // down arrow: apex at the bottom
                path.move(to: NSPoint(x: -arrowWidth / 2, y: -arrowHeight / 2))
                path.line(to: NSPoint(x: arrowWidth / 2, y: -arrowHeight / 2))
                path.line(to: NSPoint(x: 0, y: arrowHeight / 2))
            } else { // up arrow: apex at the top
                path.move(to: NSPoint(x: -arrowWidth / 2, y: arrowHeight / 2))
                path.line(to: NSPoint(x: arrowWidth / 2, y: arrowHeight / 2))
                path.line(to: NSPoint(x: 0, y: -arrowHeight / 2))
            }
            path.close()

            // Sits in the socket: back face flush with the well's top.
            let position = SCNVector3(0, -CGFloat(direction) * (gap + arrowHeight / 2), -4)
            arrowsNode.addChildNode(well(for: .scroll(direction: direction), position: position))

            let geometry = SCNShape(path: path, extrusionDepth: depth)
            geometry.chamferRadius = 4
            let material = buttonMaterial()
            let node = SCNNode(geometry: geometry)
            node.geometry?.materials = [material]
            // direction -1 (up) sits above center, +1 (down) below.
            node.position = position
            arrowsNode.addChildNode(node)
            register(.scroll(direction: direction), node: node, material: material, rest: position)
        }
    }

    /// Panel-swap chevrons, present on every panel kind: small < and >
    /// triangles on the right end of the deck that cycle the mounted panel.
    private func buildPanelSwitchers() {
        for (node, direction, control) in [
            (swapPrevNode, -1, CabinetBezelView.PanelControl.swapPanel(direction: -1)),
            (swapNextNode, 1, .swapPanel(direction: 1)),
        ] {
            deckNode.addChildNode(node)
            let position = SCNVector3(0, 0, -4)
            node.addChildNode(well(for: control, position: position))

            let path = NSBezierPath()
            if direction < 0 { // "<": apex at the left
                path.move(to: NSPoint(x: -Self.swapWidth / 2, y: 0))
                path.line(to: NSPoint(x: Self.swapWidth / 2, y: -Self.swapHeight / 2))
                path.line(to: NSPoint(x: Self.swapWidth / 2, y: Self.swapHeight / 2))
            } else { // ">": apex at the right
                path.move(to: NSPoint(x: Self.swapWidth / 2, y: 0))
                path.line(to: NSPoint(x: -Self.swapWidth / 2, y: -Self.swapHeight / 2))
                path.line(to: NSPoint(x: -Self.swapWidth / 2, y: Self.swapHeight / 2))
            }
            path.close()

            let geometry = SCNShape(path: path, extrusionDepth: 9)
            geometry.chamferRadius = 3
            let material = buttonMaterial()
            let button = SCNNode(geometry: geometry)
            button.geometry?.materials = [material]
            button.position = position
            node.addChildNode(button)
            register(control, node: button, material: material, rest: position)
        }
    }

    /// Round select button next to the d-pad, in its own socket: launches
    /// the current grid item.
    private func buildSelect() {
        deckNode.addChildNode(selectNode)

        let well = SCNNode(geometry: SCNCylinder(radius: 20, height: 10))
        well.geometry?.materials = [wellMaterial()]
        well.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        well.position = SCNVector3(0, 0, -9)
        selectNode.addChildNode(well)

        let geometry = SCNCylinder(radius: Self.selectRadius, height: 8)
        let material = buttonMaterial()
        let node = SCNNode(geometry: geometry)
        node.geometry?.materials = [material]
        node.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        selectNode.addChildNode(node)
        register(.select, node: node, material: material, rest: SCNVector3(0, 0, 0))
    }

    private func register(
        _ control: CabinetBezelView.PanelControl,
        node: SCNNode,
        material: SCNMaterial,
        rest: SCNVector3
    ) {
        nodes[control] = node
        materials[control] = material
        restPositions[control] = rest
    }

    /// Dark socket sunk into the painted deck behind a button; the button
    /// sits in it and presses deeper into it. Slightly larger than the
    /// button so a dark rim shows around it, reading as recessed. The
    /// painted bezel deck is the panel surface itself.
    private func well(for control: CabinetBezelView.PanelControl, position: SCNVector3) -> SCNNode {
        let armWidth = Self.referencePanelHeight * Self.armWidthFraction
        let armLength = Self.referencePanelHeight * Self.armLengthFraction
        let arrowWidth = Self.referencePanelHeight * Self.arrowWidthFraction
        let arrowHeight = Self.referencePanelHeight * Self.arrowHeightFraction
        let width: CGFloat
        let height: CGFloat
        switch control {
        case .dPad:
            width = armWidth + 12
            height = armLength + 12
        case .scroll:
            width = arrowWidth + 12
            height = arrowHeight + 12
        case .select:
            // The select button builds its own circular well.
            width = Self.selectRadius * 2 + 12
            height = Self.selectRadius * 2 + 12
        case .swapPanel:
            width = Self.swapWidth + 12
            height = Self.swapHeight + 12
        }
        let node = SCNNode(geometry: SCNBox(width: width, height: height, length: 10, chamferRadius: 5))
        node.geometry?.materials = [wellMaterial()]
        node.position = SCNVector3(position.x, position.y, -9)
        return node
    }

    private func wellMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = NSColor(calibratedWhite: 0.03, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: 0.05, alpha: 1)
        return material
    }

    private func buttonMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = NSColor(calibratedRed: 0.34, green: 0.3, blue: 0.19, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: 0.45, alpha: 1)
        material.emission.contents = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1)
        material.emission.intensity = 0.45
        return material
    }

    private func plateMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = NSColor(calibratedRed: 0.10, green: 0.07, blue: 0.05, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: 0.2, alpha: 1)
        return material
    }

    /// Flat painted-style text lying in the deck plane; the node's origin
    /// is the string's center, so parents position by the text's middle.
    private func labelNode(_ string: String, size: CGFloat, color: NSColor, weight: NSFont.Weight) -> SCNNode {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let text = SCNText(string: string, extrusionDepth: 0.5)
        text.font = font
        text.isWrapped = false
        text.flatness = 0.1
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .constant
        text.materials = [material, material, material]
        let node = SCNNode(geometry: text)
        let measured = (string as NSString).size(withAttributes: [.font: font])
        node.position = SCNVector3(-measured.width / 2, -measured.height / 2, 0)
        return node
    }

    // MARK: - Projection

    /// A docked controller's deck-local center x in reference units.
    private static func choiceCenterX(_ choice: ControlChoice, width: CGFloat, scale: CGFloat) -> CGFloat {
        guard let fraction = choiceXFractions[choice] else { return 0 }
        return -(0.5 - fraction) * width / scale
    }

    /// Positions the groups at their width fractions and places the camera
    /// above the deck looking down at it, like a player standing at a real
    /// cabinet.
    /// Called from `layout()` and directly from the bezel so the projection
    /// is valid even when no layout pass has run (e.g. before display).
    func updateProjection() {
        let height = max(bounds.height, 1)
        let scale = height / Self.referencePanelHeight
        root.scale = SCNVector3(scale, scale, scale)

        // Camera above the deck looking down at it — static view angle.
        // The distance fits the view height in view; the downward tilt
        // foreshortens, so divide by cos(tilt). Orientation is set as an
        // explicit pitch so projection is valid before the first render.
        let distance = (height / 2) * cos(Self.tiltAngleRadians) / tan(Self.fieldOfView * .pi / 360)
        cameraNode.position = SCNVector3(0, distance * tan(Self.tiltAngleRadians), distance)
        cameraNode.eulerAngles = SCNVector3(-Self.tiltAngleRadians, 0, 0)

        let xPoints = bounds.width * 0.22 // (0.5 - 0.28) == (0.72 - 0.5)
        dpadNode.position.x = -xPoints / scale
        p1Label?.position.x = -xPoints / scale
        arrowsNode.position.x = xPoints / scale
        p2Label?.position.x = xPoints / scale
        selectNode.position.x = -(bounds.width * (0.5 - Self.selectXFraction)) / scale
        swapPrevNode.position.x = (Self.swapPrevXFraction - 0.5) * bounds.width / scale
        swapNextNode.position.x = (Self.swapNextXFraction - 0.5) * bounds.width / scale

        for choice in ControlChoice.allCases {
            let x = Self.choiceCenterX(choice, width: bounds.width, scale: scale)
            propContainers[choice]?.position.x = x
            selectorLabels[choice]?.position.x = x
        }
        let gunX = Self.choiceCenterX(.lightGun, width: bounds.width, scale: scale)
        gunSlotNode?.position.x = gunX
        gunSlotLabel?.position.x = gunX

        // Size the deck slab to cover the whole scene rect after tilt
        // foreshortening, whatever the panel's aspect ratio.
        deckSlab?.width = bounds.width / scale + 2 * Self.deckOvershoot
    }

    // MARK: - Interaction

    /// Depresses the button with a glow flash, then springs it back.
    func press(_ control: CabinetBezelView.PanelControl) {
        guard let node = nodes[control] else { return }
        pressTasks[control]?.cancel()
        let material = materials[control]

        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.06
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        // Sink the button into its socket, below the deck surface. The
        // well's front face stays behind the pressed button's front face,
        // so it never occludes the button.
        node.position = SCNVector3(node.position.x, node.position.y - 1.5, node.position.z - 3)
        node.scale = SCNVector3(1.1, 1.1, 1)
        material?.emission.intensity = 2.2
        SCNTransaction.commit()

        pressTasks[control] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 70_000_000)
            guard let self, !Task.isCancelled else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.2
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            node.position = self.restPositions[control] ?? node.position
            node.scale = SCNVector3(1, 1, 1)
            material?.emission.intensity = 0.45
            SCNTransaction.commit()
        }
    }
}
