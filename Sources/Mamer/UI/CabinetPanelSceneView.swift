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
/// glow flash. Mouse hit testing lives in this view; gun hits route
/// through `CabinetBezelView.panelControl(at:)` / `selectorHit(at:)`,
/// which query the same rects.
///
/// The view owns the node graph and its animation state. Dimensions live
/// in `PanelGeometry`, placement and hit rects in `PanelLayout` /
/// `PanelProjection` (pure, shared by rendering and hit testing), and
/// stateless node factories in `PanelSceneBuilder`.
@MainActor
final class CabinetPanelSceneView: SCNView {
    /// Panel height the geometry constants are authored for.
    static let referencePanelHeight: CGFloat = PanelGeometry.referencePanelHeight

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
    /// Button nodes, materials, and rest positions keyed by control, for
    /// press animation.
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
        PanelLayout.localRect(for: control)
    }

    /// Hit rects for `rect` (the panel inset rect, the same frame the scene
    /// occupies), projected through the same tilted deck and camera
    /// `updateProjection` configures. Analytic — valid before the first
    /// render, unlike `projectPoint` — and padded to absorb the renderer's
    /// sub-pixel placement drift. Read-only: depends only on `rect` and the
    /// mounted `kind`, never on this view's frame.
    func projectedRects(in rect: NSRect) -> [CabinetBezelView.PanelControl: NSRect] {
        PanelLayout.projectedRects(for: kind, in: rect)
    }

    /// A docked controller's screen-space hit rect for `rect`, projected
    /// through the deck tilt (and the gun's slot lean). Padded like the
    /// button rects.
    func selectorRect(for choice: ControlChoice, in rect: NSRect) -> NSRect {
        PanelLayout.selectorRect(for: choice, in: rect)
    }

    /// The docked controller under `point` in `rect`'s coordinates.
    func selectorHit(at point: NSPoint, in rect: NSRect) -> ControlChoice? {
        PanelLayout.selectorHit(at: point, in: rect)
    }

    /// Returns the control under `point` in `rect`'s coordinates. When the
    /// padded rects overlap, the control whose center is nearest wins.
    func control(at point: NSPoint, in rect: NSRect) -> CabinetBezelView.PanelControl? {
        PanelLayout.control(at: point, for: kind, in: rect)
    }

    /// Scene world position of a control's button node, as placed by
    /// `updateProjection`. Lets tests pin the rendered placement against
    /// the analytic hit rects.
    func worldPosition(of control: CabinetBezelView.PanelControl) -> SIMD3<Float>? {
        nodes[control]?.simdWorldPosition
    }

    /// Scene world position of a docked controller prop, when mounted.
    func worldPosition(of choice: ControlChoice) -> SIMD3<Float>? {
        propContainers[choice]?.simdWorldPosition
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
        cameraNode.camera?.fieldOfView = PanelGeometry.fieldOfView
        cameraNode.camera?.zNear = 1
        cameraNode.camera?.zFar = 1000
        cameraNode.position = SCNVector3(0, 0, 160)
        scene.rootNode.addChildNode(cameraNode)
        pointOfView = cameraNode

        scene.rootNode.addChildNode(root)

        // Deck slab the controls rest on, tilted up toward the viewer.
        deckNode.eulerAngles = SCNVector3(-PanelGeometry.panelTiltRadians, 0, 0)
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
        let slab = SCNBox(width: 1, height: PanelGeometry.referencePanelHeight + 2 * PanelGeometry.deckOvershoot, length: 6, chamferRadius: 18)
        slab.materials = [PanelSceneBuilder.plateMaterial()]
        let slabNode = SCNNode(geometry: slab)
        // Top face at deck-local z = -14, flush with the bottoms of the
        // control wells.
        slabNode.position = SCNVector3(0, 0, -17)
        deckNode.addChildNode(slabNode)
        deckSlab = slab
    }

    /// Painted-style P1/P2 labels on the deck itself so they tilt with it.
    private func buildPlayerLabels() {
        p1Label = PanelSceneBuilder.labelNode("P1", size: 11, color: NSColor(calibratedWhite: 0.45, alpha: 1), weight: .bold)
        p1Label?.position = SCNVector3(0, -42, -13.6)
        deckNode.addChildNode(p1Label!)
        p2Label = PanelSceneBuilder.labelNode("P2", size: 11, color: NSColor(calibratedWhite: 0.45, alpha: 1), weight: .bold)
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
        let coinLabel = PanelSceneBuilder.labelNode("INSERT COIN", size: 12, color: NSColor(calibratedWhite: 0.55, alpha: 1), weight: .semibold)
        coinLabel.position = SCNVector3(0, 0, -12.4)
        deckNode.addChildNode(coinLabel)
    }

    // MARK: - Control selector (light gun, fight stick, gamepad)

    private func buildControlSelector() {
        // Hole trim on the deck where the gun's muzzle enters it.
        let slot = SCNNode(geometry: SCNBox(width: PanelGeometry.gunSlotWidth, height: PanelGeometry.gunSlotHeight, length: 1.5, chamferRadius: 5))
        slot.geometry?.materials = [PanelSceneBuilder.wellMaterial()]
        slot.position = SCNVector3(0, 3, -13.3)
        deckNode.addChildNode(slot)
        gunSlotNode = slot

        let gunLabel = PanelSceneBuilder.labelNode("LIGHT GUN", size: 12, color: NSColor(calibratedWhite: 0.5, alpha: 1), weight: .semibold)
        gunLabel.position = SCNVector3(0, -38, -13.6)
        deckNode.addChildNode(gunLabel)
        gunSlotLabel = gunLabel

        for choice in [ControlChoice.fightStick, .gamepad] {
            let label = PanelSceneBuilder.labelNode(choice.title.uppercased(), size: 12, color: NSColor(calibratedWhite: 0.5, alpha: 1), weight: .semibold)
            label.position = SCNVector3(0, -38, -13.6)
            deckNode.addChildNode(label)
            selectorLabels[choice] = label
        }

        if let gun = PanelSceneBuilder.sharedGunNode {
            attachProp(.lightGun, gun)
        }
        let (stick, stickMaterials) = PanelSceneBuilder.fightStickProp()
        attachProp(.fightStick, stick, materials: stickMaterials)
        let (pad, padMaterials) = PanelSceneBuilder.gamepadProp()
        attachProp(.gamepad, pad, materials: padMaterials)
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
            material.emission.contents = PanelSceneBuilder.glowColor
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
                ? SCNVector3(x, PanelGeometry.gunCenterY + 1, PanelGeometry.gunCenterZ + 4)
                : SCNVector3(x, PanelGeometry.gunCenterY, PanelGeometry.gunCenterZ)
        case .fightStick:
            container.position = SCNVector3(x, 0, PanelGeometry.fightStickRestZ + (isSelected ? PanelGeometry.selectionLift : 0))
        case .gamepad:
            container.position = SCNVector3(x, 0, PanelGeometry.gamepadRestZ + (isSelected ? PanelGeometry.selectionLift : 0))
        }
        for material in propMaterials[choice] ?? [] {
            material.emission.contents = PanelSceneBuilder.glowColor
            material.emission.intensity = isSelected ? 1.1 : 0
        }
        if animated {
            SCNTransaction.commit()
        }
    }

    // MARK: - Controls furniture

    private func buildDPad() {
        deckNode.addChildNode(dpadNode)

        let armLength = PanelGeometry.referencePanelHeight * PanelGeometry.armLengthFraction
        let armWidth = PanelGeometry.referencePanelHeight * PanelGeometry.armWidthFraction
        let gap = PanelGeometry.referencePanelHeight * PanelGeometry.gapFraction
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
            dpadNode.addChildNode(PanelSceneBuilder.well(for: control, position: position))
            let material = PanelSceneBuilder.buttonMaterial()
            let node = SCNNode(geometry: SCNBox(width: armWidth, height: armLength, length: depth, chamferRadius: 5))
            node.geometry?.materials = [material]
            node.position = position
            dpadNode.addChildNode(node)
            register(control, node: node, material: material, rest: position)
        }

        // Hub socket.
        let hubWell = SCNNode(geometry: SCNCylinder(radius: 11, height: 10))
        hubWell.geometry?.materials = [PanelSceneBuilder.wellMaterial()]
        hubWell.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        hubWell.position = SCNVector3(0, 0, -9)
        dpadNode.addChildNode(hubWell)

        let hub = SCNNode(geometry: SCNSphere(radius: 7))
        hub.geometry?.materials = [PanelSceneBuilder.plateMaterial()]
        // Sits on the hub socket's top face instead of floating above it.
        hub.position = SCNVector3(0, 0, 3)
        dpadNode.addChildNode(hub)
    }

    private func buildArrows() {
        deckNode.addChildNode(arrowsNode)

        let arrowWidth = PanelGeometry.referencePanelHeight * PanelGeometry.arrowWidthFraction
        let arrowHeight = PanelGeometry.referencePanelHeight * PanelGeometry.arrowHeightFraction
        let gap = PanelGeometry.referencePanelHeight * PanelGeometry.arrowGapFraction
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
            arrowsNode.addChildNode(PanelSceneBuilder.well(for: .scroll(direction: direction), position: position))

            let geometry = SCNShape(path: path, extrusionDepth: depth)
            geometry.chamferRadius = 4
            let material = PanelSceneBuilder.buttonMaterial()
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
            node.addChildNode(PanelSceneBuilder.well(for: control, position: position))

            let path = NSBezierPath()
            if direction < 0 { // "<": apex at the left
                path.move(to: NSPoint(x: -PanelGeometry.swapWidth / 2, y: 0))
                path.line(to: NSPoint(x: PanelGeometry.swapWidth / 2, y: -PanelGeometry.swapHeight / 2))
                path.line(to: NSPoint(x: PanelGeometry.swapWidth / 2, y: PanelGeometry.swapHeight / 2))
            } else { // ">": apex at the right
                path.move(to: NSPoint(x: PanelGeometry.swapWidth / 2, y: 0))
                path.line(to: NSPoint(x: -PanelGeometry.swapWidth / 2, y: -PanelGeometry.swapHeight / 2))
                path.line(to: NSPoint(x: -PanelGeometry.swapWidth / 2, y: PanelGeometry.swapHeight / 2))
            }
            path.close()

            let geometry = SCNShape(path: path, extrusionDepth: 9)
            geometry.chamferRadius = 3
            let material = PanelSceneBuilder.buttonMaterial()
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
        well.geometry?.materials = [PanelSceneBuilder.wellMaterial()]
        well.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        well.position = SCNVector3(0, 0, -9)
        selectNode.addChildNode(well)

        let geometry = SCNCylinder(radius: PanelGeometry.selectRadius, height: 8)
        let material = PanelSceneBuilder.buttonMaterial()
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

    // MARK: - Projection

    /// Positions the groups at their width fractions and places the camera
    /// above the deck looking down at it, like a player standing at a real
    /// cabinet. Placement and camera both come from `PanelLayout` /
    /// `PanelProjection`, the same source the hit rects project through.
    /// Called from `layout()` and directly from the bezel's layout so the
    /// scene is placed even before this view's own layout pass has run.
    func updateProjection() {
        let width = bounds.width
        let height = max(bounds.height, 1)
        let scale = PanelLayout.scale(forHeight: height)
        root.scale = SCNVector3(scale, scale, scale)

        // Camera above the deck looking down at it — static view angle.
        // Orientation is set as an explicit pitch so projection is valid
        // before the first render.
        let projection = PanelProjection(rect: NSRect(x: 0, y: 0, width: width, height: height))
        cameraNode.position = SCNVector3(0, projection.cameraHeight, projection.cameraDistance)
        cameraNode.eulerAngles = SCNVector3(-PanelGeometry.tiltAngleRadians, 0, 0)

        // Group nodes live in reference units under the scaled root.
        func groupX(_ control: CabinetBezelView.PanelControl) -> CGFloat {
            PanelLayout.groupOffsetX(for: control, width: width) / scale
        }
        let dPadX = groupX(.dPad(dx: 0, dy: 1))
        let arrowsX = groupX(.scroll(direction: 1))
        dpadNode.position.x = dPadX
        p1Label?.position.x = dPadX
        arrowsNode.position.x = arrowsX
        p2Label?.position.x = arrowsX
        selectNode.position.x = groupX(.select)
        swapPrevNode.position.x = groupX(.swapPanel(direction: -1))
        swapNextNode.position.x = groupX(.swapPanel(direction: 1))

        for choice in ControlChoice.allCases {
            let x = PanelLayout.choiceCenterX(choice, width: width, scale: scale)
            propContainers[choice]?.position.x = x
            selectorLabels[choice]?.position.x = x
        }
        let gunX = PanelLayout.choiceCenterX(.lightGun, width: width, scale: scale)
        gunSlotNode?.position.x = gunX
        gunSlotLabel?.position.x = gunX

        // Size the deck slab to cover the whole scene rect after tilt
        // foreshortening, whatever the panel's aspect ratio.
        deckSlab?.width = width / scale + 2 * PanelGeometry.deckOvershoot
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
