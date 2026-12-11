import Foundation
import simd

/// Authored dimensions of the cabinet control panel. Geometry is authored
/// against a reference panel height of 115 points (a 720p window) and
/// scaled with the panel. Scene construction (`CabinetPanelSceneView`,
/// `PanelSceneBuilder`) and hit-rect projection (`PanelLayout`) both read
/// these, so rendered furniture and hit rects cannot drift apart.
enum PanelGeometry {
    /// Panel height the geometry constants are authored for.
    static let referencePanelHeight: CGFloat = 115
    static let fieldOfView: CGFloat = 40
    /// How steeply the viewer looks down at the deck, like standing at a
    /// real cabinet.
    static let tiltAngleRadians: CGFloat = 2 * .pi / 180
    /// How far the deck surface tilts up toward the viewer. The deck group
    /// rotates this much about the X axis (top edge up and away, normal
    /// tilted up at the camera), so the panel reads as a real sloped deck.
    static let panelTiltRadians: CGFloat = 30 * .pi / 180
    /// Deck overhang past the scene edges in reference units. The tilt
    /// foreshortens the slab, so it must overshoot to still cover the
    /// painted deck behind it.
    static let deckOvershoot: CGFloat = 45

    /// Button geometry as fractions of the reference panel height.
    static let armLengthFraction: CGFloat = 0.26
    static let armWidthFraction: CGFloat = 0.23
    static let gapFraction: CGFloat = 0.05
    static let arrowWidthFraction: CGFloat = 0.31
    static let arrowHeightFraction: CGFloat = 0.26
    static let arrowGapFraction: CGFloat = 0.035
    /// Group centers as fractions of the panel width from the left edge.
    static let dPadXFraction: CGFloat = 0.28
    static let arrowXFraction: CGFloat = 0.72
    static let selectXFraction: CGFloat = 0.40
    /// Radius of the round select button, in reference units.
    static let selectRadius: CGFloat = 15
    /// Panel-swap chevrons on the right end of the deck, present on every
    /// panel kind. Fractions from the left edge.
    static let swapPrevXFraction: CGFloat = 0.82
    static let swapNextXFraction: CGFloat = 0.90
    static let swapWidth: CGFloat = 20
    static let swapHeight: CGFloat = 16

    /// Control-selector geometry, in reference units unless noted.
    /// Center x of each docked controller as a fraction of the panel width
    /// from the left edge. The swap chevrons own the right end of the deck,
    /// so the slots stop short of them.
    static let choiceXFractions: [ControlChoice: CGFloat] = [
        .lightGun: 0.18,
        .fightStick: 0.46,
        .gamepad: 0.67,
    ]
    /// The shipped model is ~0.25 units long; this puts the visible grip
    /// end at roughly half the panel height.
    static let gunScale: CGFloat = 300
    /// Holster lean: the gun stands roughly perpendicular to the deck with
    /// its grip tipped up-screen toward the viewer and the muzzle sunk
    /// forward-down into the hole, like an arcade gun holster.
    static let gunLeanRadians: CGFloat = 15 * .pi / 180
    /// Gun node position on the deck (deck-local).
    static let gunCenterY: CGFloat = 5
    static let gunCenterZ: CGFloat = -6
    /// Gun bounding box in deck reference units, model bbox scaled and
    /// aimed muzzle-down: thickness across deck x, width across deck y,
    /// length along the (leaning) gun axis.
    static let gunHalfThick: CGFloat = 5.2
    static let gunHalfWidth: CGFloat = 25.7
    static let gunHalfLength: CGFloat = 37.1
    /// Hole trim on the deck surface around where the muzzle enters it.
    static let gunSlotWidth: CGFloat = 18
    static let gunSlotHeight: CGFloat = 56
    /// Prop rest heights above the deck (deck-local z): the fight stick's
    /// base sits on the slab top, the gamepad body lies on it. Selected
    /// props lift by `selectionLift`.
    static let fightStickRestZ: CGFloat = -11
    static let gamepadRestZ: CGFloat = -12
    static let selectionLift: CGFloat = 6
    /// Hit rect half extents (reference units) for the primitive props.
    static let fightStickHitHalfWidth: CGFloat = 24
    static let fightStickHitHalfHeight: CGFloat = 46
    static let gamepadHitHalfWidth: CGFloat = 32
    static let gamepadHitHalfHeight: CGFloat = 24

    /// Extra slack around each projected rect. The renderer's exact pixel
    /// placement can drift a few points from the analytic projection;
    /// generous targets keep the buttons reliably shootable.
    static let hitPadding: CGFloat = 20
}

/// Camera geometry for a panel rect. The single source of the camera's
/// placement: `CabinetPanelSceneView.updateProjection` positions the
/// SceneKit camera from `cameraDistance`/`cameraHeight`, and the hit rects
/// project through the same values, so they track the renderer exactly.
/// Analytic — valid before the first render.
struct PanelProjection {
    /// Camera distance from the deck origin along +z. Fits the rect's
    /// height in view; the downward tilt foreshortens, hence cos(tilt).
    let cameraDistance: CGFloat
    /// Camera height above the deck origin (+y), giving the downward tilt.
    let cameraHeight: CGFloat
    let camera: SIMD3<Float>
    let forward: SIMD3<Float>
    let right: SIMD3<Float>
    let up: SIMD3<Float>
    let focal: Float
    let center: CGPoint

    init(rect: CGRect) {
        let fovHalf = PanelGeometry.fieldOfView * .pi / 360
        let distance = (rect.height / 2) * cos(PanelGeometry.tiltAngleRadians) / tan(fovHalf)
        let height = distance * tan(PanelGeometry.tiltAngleRadians)
        let camera = SIMD3<Float>(0, Float(height), Float(distance))
        let forward = simd_normalize(SIMD3<Float>(0, 0, 0) - camera)
        let right = SIMD3<Float>(1, 0, 0)
        cameraDistance = distance
        cameraHeight = height
        self.camera = camera
        self.forward = forward
        self.right = right
        up = simd_cross(right, forward)
        focal = Float((rect.height / 2) / tan(fovHalf))
        center = CGPoint(x: rect.midX, y: rect.midY)
    }

    /// Screen position of a scene world point, or nil when it lies behind
    /// (or on) the camera plane.
    func point(forWorld world: SIMD3<Float>) -> CGPoint? {
        let view = world - camera
        let depth = simd_dot(view, forward)
        guard depth > 0.01 else { return nil }
        return CGPoint(
            x: center.x + CGFloat(simd_dot(view, right) / depth * focal),
            y: center.y + CGFloat(simd_dot(view, up) / depth * focal)
        )
    }

    /// Screen-space bounding box of the visible `corners`, padded with
    /// `PanelGeometry.hitPadding`.
    func paddedBounds(ofWorld corners: [SIMD3<Float>]) -> CGRect {
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for corner in corners {
            guard let screen = point(forWorld: corner) else { continue }
            minX = min(minX, screen.x)
            maxX = max(maxX, screen.x)
            minY = min(minY, screen.y)
            maxY = max(maxY, screen.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .insetBy(dx: -PanelGeometry.hitPadding, dy: -PanelGeometry.hitPadding)
    }

    /// Rotates a deck-local point (already scaled to points) by the deck
    /// tilt about the X axis, into scene world coordinates. Mirrors the
    /// rotation the scene applies to its deck node.
    static func tilted(_ point: SIMD3<Float>) -> SIMD3<Float> {
        let c = Float(cos(PanelGeometry.panelTiltRadians))
        let s = Float(sin(PanelGeometry.panelTiltRadians))
        // Rx(-panelTilt): far deck edge up and away, normal up at the camera.
        return SIMD3<Float>(point.x, point.y * c + point.z * s, -point.y * s + point.z * c)
    }

    /// Rotates a deck-plane point (z = 0) by the deck tilt, into scene
    /// world coordinates.
    static func deckPoint(x: CGFloat, y: CGFloat) -> SIMD3<Float> {
        tilted(SIMD3<Float>(Float(x), Float(y), 0))
    }
}

/// Where the panel furniture sits and which screen rects it answers to.
/// Pure functions of the panel rect and mounted kind: the scene positions
/// its nodes from `groupOffsetX`/`choiceCenterX`, and hit testing projects
/// the same placements through `PanelProjection`.
enum PanelLayout {
    /// Points per reference unit for a panel of `height`.
    static func scale(forHeight height: CGFloat) -> CGFloat {
        height / PanelGeometry.referencePanelHeight
    }

    /// The controls mounted for `kind`. The panel-swap chevrons are present
    /// on every panel kind; the rest only when the panel has buttons.
    static func controls(for kind: CabinetPanelKind) -> [CabinetBezelView.PanelControl] {
        var controls: [CabinetBezelView.PanelControl] = [
            .swapPanel(direction: -1),
            .swapPanel(direction: 1),
        ]
        if kind == .controls {
            controls += [
                .dPad(dx: 0, dy: 1),
                .dPad(dx: 0, dy: -1),
                .dPad(dx: -1, dy: 0),
                .dPad(dx: 1, dy: 0),
                .scroll(direction: -1),
                .scroll(direction: 1),
                .select,
            ]
        }
        return controls
    }

    /// Horizontal offset, in points from the panel's center, of the group a
    /// control belongs to. The scene divides by the scale to place the
    /// group node in reference units.
    static func groupOffsetX(for control: CabinetBezelView.PanelControl, width: CGFloat) -> CGFloat {
        switch control {
        case .dPad:
            return -(0.5 - PanelGeometry.dPadXFraction) * width
        case .scroll:
            return (PanelGeometry.arrowXFraction - 0.5) * width
        case .select:
            return -(0.5 - PanelGeometry.selectXFraction) * width
        case .swapPanel(let direction):
            let fraction = direction < 0 ? PanelGeometry.swapPrevXFraction : PanelGeometry.swapNextXFraction
            return (fraction - 0.5) * width
        }
    }

    /// A docked controller's deck-local center x in reference units.
    static func choiceCenterX(_ choice: ControlChoice, width: CGFloat, scale: CGFloat) -> CGFloat {
        guard let fraction = PanelGeometry.choiceXFractions[choice] else { return 0 }
        return -(0.5 - fraction) * width / scale
    }

    /// The button's front-face rect in group-local reference units, z = 0.
    static func localRect(for control: CabinetBezelView.PanelControl) -> CGRect {
        let reference = PanelGeometry.referencePanelHeight
        let armLength = reference * PanelGeometry.armLengthFraction
        let armWidth = reference * PanelGeometry.armWidthFraction
        let gap = reference * PanelGeometry.gapFraction
        let arrowWidth = reference * PanelGeometry.arrowWidthFraction
        let arrowHeight = reference * PanelGeometry.arrowHeightFraction
        let arrowGap = reference * PanelGeometry.arrowGapFraction
        let selectRadius = PanelGeometry.selectRadius

        switch control {
        case .dPad(let dx, let dy):
            switch (dx, dy) {
            case (0, 1): return CGRect(x: -armWidth / 2, y: gap, width: armWidth, height: armLength)
            case (0, -1): return CGRect(x: -armWidth / 2, y: -gap - armLength, width: armWidth, height: armLength)
            case (-1, 0): return CGRect(x: -gap - armLength, y: -armWidth / 2, width: armLength, height: armWidth)
            default: return CGRect(x: gap, y: -armWidth / 2, width: armLength, height: armWidth)
            }
        case .scroll(let direction):
            let y = direction > 0 ? -arrowGap - arrowHeight : arrowGap
            return CGRect(x: -arrowWidth / 2, y: y, width: arrowWidth, height: arrowHeight)
        case .select:
            return CGRect(x: -selectRadius, y: -selectRadius, width: selectRadius * 2, height: selectRadius * 2)
        case .swapPanel:
            return CGRect(
                x: -PanelGeometry.swapWidth / 2,
                y: -PanelGeometry.swapHeight / 2,
                width: PanelGeometry.swapWidth,
                height: PanelGeometry.swapHeight
            )
        }
    }

    /// Padded screen-space hit rects for the controls `kind` mounts, for a
    /// scene occupying `rect`.
    static func projectedRects(
        for kind: CabinetPanelKind,
        in rect: CGRect
    ) -> [CabinetBezelView.PanelControl: CGRect] {
        let scale = Self.scale(forHeight: rect.height)
        let projection = PanelProjection(rect: rect)

        var result: [CabinetBezelView.PanelControl: CGRect] = [:]
        for control in controls(for: kind) {
            let offsetX = groupOffsetX(for: control, width: rect.width)
            let local = localRect(for: control)
            let corners = [
                CGPoint(x: local.minX, y: local.minY),
                CGPoint(x: local.minX, y: local.maxY),
                CGPoint(x: local.maxX, y: local.minY),
                CGPoint(x: local.maxX, y: local.maxY),
            ].map { corner in
                PanelProjection.deckPoint(x: corner.x * scale + offsetX, y: corner.y * scale)
            }
            result[control] = projection.paddedBounds(ofWorld: corners)
        }
        return result
    }

    /// The control under `point` in `rect`'s coordinates. When the padded
    /// rects overlap, the control whose center is nearest wins.
    static func control(
        at point: CGPoint,
        for kind: CabinetPanelKind,
        in rect: CGRect
    ) -> CabinetBezelView.PanelControl? {
        var best: (control: CabinetBezelView.PanelControl, distance: CGFloat)?
        for (control, controlRect) in projectedRects(for: kind, in: rect) where controlRect.contains(point) {
            let dx = point.x - controlRect.midX
            let dy = point.y - controlRect.midY
            let distance = dx * dx + dy * dy
            if let current = best, current.distance <= distance { continue }
            best = (control, distance)
        }
        return best?.control
    }

    /// A docked controller's padded screen-space hit rect for a scene
    /// occupying `rect`, projected through the deck tilt (and, for the gun,
    /// its holster lean). The primitive props lie flat on the deck, so
    /// their deck-plane corners project directly.
    static func selectorRect(for choice: ControlChoice, in rect: CGRect) -> CGRect {
        let scale = Self.scale(forHeight: rect.height)
        let projection = PanelProjection(rect: rect)
        let centerX = choiceCenterX(choice, width: rect.width, scale: scale)

        let corners: [SIMD3<Float>]
        switch choice {
        case .lightGun:
            corners = gunCorners(centerX: centerX, scale: scale)
        case .fightStick:
            corners = deckCorners(
                centerX: centerX,
                halfWidth: PanelGeometry.fightStickHitHalfWidth,
                halfHeight: PanelGeometry.fightStickHitHalfHeight,
                scale: scale
            )
        case .gamepad:
            corners = deckCorners(
                centerX: centerX,
                halfWidth: PanelGeometry.gamepadHitHalfWidth,
                halfHeight: PanelGeometry.gamepadHitHalfHeight,
                scale: scale
            )
        }
        return projection.paddedBounds(ofWorld: corners)
    }

    /// The docked controller under `point` in `rect`'s coordinates.
    static func selectorHit(at point: CGPoint, in rect: CGRect) -> ControlChoice? {
        ControlChoice.allCases.first { selectorRect(for: $0, in: rect).contains(point) }
    }

    /// The eight corners of the docked gun's bounding box in scene world
    /// coordinates.
    private static func gunCorners(centerX: CGFloat, scale: CGFloat) -> [SIMD3<Float>] {
        let sinLean = CGFloat(sin(PanelGeometry.gunLeanRadians))
        let cosLean = CGFloat(cos(PanelGeometry.gunLeanRadians))
        var corners: [SIMD3<Float>] = []
        for sx in [-1, 1] as [CGFloat] {
            for sy in [-1, 1] as [CGFloat] {
                for sz in [-1, 1] as [CGFloat] {
                    // Gun-local corner, then the holster lean about the
                    // deck's horizontal axis (grip tips up-screen), then
                    // onto the deck.
                    let x = sx * PanelGeometry.gunHalfThick
                    let y = sy * PanelGeometry.gunHalfWidth + sz * PanelGeometry.gunHalfLength * sinLean
                    let z = sz * PanelGeometry.gunHalfLength * cosLean
                    let deck = SIMD3<Float>(
                        Float((x + centerX) * scale),
                        Float((y + PanelGeometry.gunCenterY) * scale),
                        Float((z + PanelGeometry.gunCenterZ) * scale)
                    )
                    corners.append(PanelProjection.tilted(deck))
                }
            }
        }
        return corners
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
            CGPoint(x: -halfWidth, y: -halfHeight),
            CGPoint(x: -halfWidth, y: halfHeight),
            CGPoint(x: halfWidth, y: -halfHeight),
            CGPoint(x: halfWidth, y: halfHeight),
        ].map { corner in
            PanelProjection.deckPoint(x: (centerX + corner.x) * scale, y: corner.y * scale)
        }
    }
}
