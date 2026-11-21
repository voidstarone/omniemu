import AppKit
import SceneKit

/// 3D control panel scene: a d-pad and up/down scroll arrows rendered as
/// physical buttons floating over the bezel's painted deck. The camera
/// stays fixed at a downward angle, like standing at a real cabinet; a
/// press depresses the button with a glow flash. Input hit testing lives in
/// this view; gun hits route through the bezel's shared rects.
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

    /// Fired on a mouse press over a control.
    var onControl: ((CabinetBezelView.PanelControl) -> Void)?

    private let root = SCNNode()
    private let cameraNode = SCNNode()
    private let dpadNode = SCNNode()
    private let arrowsNode = SCNNode()
    private let selectNode = SCNNode()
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

    /// Receives mouse events only over a control; elsewhere clicks fall
    /// through to the bezel. The point arrives in the superview's
    /// coordinates, so convert before testing the local rects.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return control(at: local, in: bounds) != nil ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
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
        }
    }

    /// Extra slack around each projected rect. The renderer's exact pixel
    /// placement can drift a few points from `projectPoint`; generous
    /// targets keep the buttons reliably shootable.
    private static let hitPadding: CGFloat = 20

    /// Hit rects for `rect` (the panel inset rect, the same frame the scene
    /// occupies), projected through the same tilted camera `updateProjection`
    /// configures. Analytic — valid before the first render, unlike
    /// `projectPoint` — and padded with `hitPadding` to absorb the
    /// renderer's sub-pixel placement drift.
    func projectedRects(in rect: NSRect) -> [CabinetBezelView.PanelControl: NSRect] {
        let scale = rect.height / Self.referencePanelHeight
        let fovHalf = Self.fieldOfView * .pi / 360
        let distance = (rect.height / 2) * cos(Self.tiltAngleRadians) / tan(fovHalf)
        let camera = SIMD3<Float>(0, Float(distance * tan(Self.tiltAngleRadians)), Float(distance))
        let forward = simd_normalize(SIMD3<Float>(0, 0, 0) - camera)
        let right = SIMD3<Float>(1, 0, 0)
        let up = simd_cross(right, forward)
        let focalFactor = (rect.height / 2) / tan(fovHalf)

        let groupX: [CabinetBezelView.PanelControl: CGFloat] = [
            .dPad(dx: 0, dy: 1): -(0.5 - Self.dPadXFraction) * rect.width,
            .dPad(dx: 0, dy: -1): -(0.5 - Self.dPadXFraction) * rect.width,
            .dPad(dx: -1, dy: 0): -(0.5 - Self.dPadXFraction) * rect.width,
            .dPad(dx: 1, dy: 0): -(0.5 - Self.dPadXFraction) * rect.width,
            .scroll(direction: -1): (Self.arrowXFraction - 0.5) * rect.width,
            .scroll(direction: 1): (Self.arrowXFraction - 0.5) * rect.width,
            .select: -(0.5 - Self.selectXFraction) * rect.width,
        ]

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
                let world = SIMD3<Float>(
                    Float(corner.x * scale + offsetX),
                    Float(corner.y * scale),
                    0
                )
                let view = world - camera
                let depth = simd_dot(view, forward)
                guard depth > 0.01 else { continue }
                let screenX = CGFloat(simd_dot(view, right) / depth * Float(focalFactor))
                let screenY = CGFloat(simd_dot(view, up) / depth * Float(focalFactor))
                minX = min(minX, rect.midX + screenX)
                maxX = max(maxX, rect.midX + screenX)
                minY = min(minY, rect.midY + screenY)
                maxY = max(maxY, rect.midY + screenY)
            }
            result[control] = NSRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                .insetBy(dx: -Self.hitPadding, dy: -Self.hitPadding)
        }
        return result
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

        buildDPad()
        buildArrows()
        buildSelect()
    }

    private func buildDPad() {
        root.addChildNode(dpadNode)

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
        dpadNode.addChildNode(hub)
    }

    private func buildArrows() {
        root.addChildNode(arrowsNode)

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

            let position = SCNVector3(0, -CGFloat(direction) * (gap + arrowHeight / 2), 0)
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

    /// Round select button next to the d-pad, in its own socket: launches
    /// the current grid item.
    private func buildSelect() {
        root.addChildNode(selectNode)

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

    // MARK: - Projection

    /// Positions the groups at the panel's 0.28/0.72 width fractions and
    /// places the camera above the deck looking down at it, like a player
    /// standing at a real cabinet.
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
        arrowsNode.position.x = xPoints / scale
        selectNode.position.x = -(bounds.width * (0.5 - Self.selectXFraction)) / scale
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
