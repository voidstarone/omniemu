import AppKit
import SceneKit
import simd

/// The SceneKit nodes one docked controller mounts on the deck.
struct SelectorPropNodes {
    /// The prop itself; lifts and glows when selected. Its pose comes from
    /// `SelectorProp.pose(selected:)`.
    let prop: SCNNode
    /// Materials that glow on selection and flash on a press.
    let glowMaterials: [SCNMaterial]
    /// Static deck fittings (a holster's hole trim) authored around x = 0
    /// in deck-local units; the scene slides them to the slot's x.
    let fixtures: [SCNNode]
}

/// The models OmniEmu ships for props, each loaded once and re-parented on
/// every selector mount. Loading parses a file, so the first mount pays a
/// short one-time hitch.
@MainActor
final class SelectorPropModels {
    private let resources: Bundle
    private(set) lazy var gun: SCNNode? = LightGunProp.loadGunNode(from: resources)

    init(resources: Bundle) {
        self.resources = resources
    }
}

/// The 3D prop standing for one `ControlChoice` on the control-selector
/// deck, and the volume it answers gun shots and clicks over. All values
/// are deck-local reference units (see `PanelGeometry`). The scene places
/// the prop at its slot's x; the prop owns everything else.
protocol SelectorProp: Sendable {
    /// Share of the selector span this prop's slot takes, relative to an
    /// ordinary prop (1). Props whose projection spreads wide take more.
    var slotWeight: CGFloat { get }
    /// Deck-local y and z of the prop node, at rest or selected.
    func pose(selected: Bool) -> (y: CGFloat, z: CGFloat)
    /// Scene world corners of the hit volume for a prop at deck-local
    /// `centerX`, for a panel drawn at `scale` points per reference unit.
    func hitCorners(centerX: CGFloat, scale: CGFloat) -> [SIMD3<Float>]
    /// Builds detached nodes for one mount, or nil when the prop's assets
    /// are unavailable (the slot then stays empty but keeps its label).
    @MainActor func makeNodes(from models: SelectorPropModels) -> SelectorPropNodes?
}

extension SelectorProp {
    var slotWeight: CGFloat { 1 }
}

/// A prop that stands on the deck and lifts straight up when selected; its
/// hit volume is a deck-plane rectangle around its center.
protocol DeckStandingProp: SelectorProp {
    /// Prop z at rest; the base sits on the slab top.
    var restZ: CGFloat { get }
    var hitHalfWidth: CGFloat { get }
    var hitHalfHeight: CGFloat { get }
}

extension DeckStandingProp {
    func pose(selected: Bool) -> (y: CGFloat, z: CGFloat) {
        (0, restZ + (selected ? PanelGeometry.selectionLift : 0))
    }

    func hitCorners(centerX: CGFloat, scale: CGFloat) -> [SIMD3<Float>] {
        PanelLayout.deckCorners(centerX: centerX, halfWidth: hitHalfWidth, halfHeight: hitHalfHeight, scale: scale)
    }
}

/// Material helpers shared by the primitive props.
@MainActor
private enum PropMaterial {
    /// Plain, non-glowing material (bases that stay dark when selected).
    static func matte(_ color: NSColor, specular: CGFloat = 0.25) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.specular.contents = NSColor(calibratedWhite: specular, alpha: 1)
        return material
    }

    /// Material that starts unlit and glows on selection.
    static func glowing(_ color: NSColor, specular: CGFloat) -> SCNMaterial {
        let material = matte(color, specular: specular)
        material.emission.contents = PanelSceneBuilder.glowColor
        material.emission.intensity = 0
        return material
    }

    /// Dark base plate every standing prop rests on.
    static func basePlate(width: CGFloat, height: CGFloat, length: CGFloat) -> (SCNNode, SCNMaterial) {
        let material = matte(NSColor(calibratedRed: 0.14, green: 0.11, blue: 0.08, alpha: 1))
        let node = SCNNode(geometry: SCNBox(width: width, height: height, length: length, chamferRadius: 4))
        node.geometry?.materials = [material]
        return (node, material)
    }

    /// Cylinder rising along the deck normal. Cylinders ship with their
    /// axis along Y, so tip it over about X.
    static func upright(_ geometry: SCNGeometry, material: SCNMaterial) -> SCNNode {
        let node = SCNNode(geometry: geometry)
        node.geometry?.materials = [material]
        node.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)
        return node
    }
}

// MARK: - Light gun

/// The shipped gun model docked muzzle-down in a holster hole, grip tipped
/// up-screen toward the viewer. Slides out of the hole when selected.
struct LightGunProp: SelectorProp {
    /// The gun stands tall toward the camera, so perspective spreads its
    /// hit volume well past its thickness; give it a wider slot.
    let slotWeight: CGFloat = 2
    /// The shipped model is ~0.25 units long; this puts the visible grip
    /// end at roughly half the panel height.
    static let scale: CGFloat = 300
    /// Holster lean: the gun stands roughly perpendicular to the deck with
    /// its grip tipped up-screen toward the viewer and the muzzle sunk
    /// forward-down into the hole, like an arcade gun holster.
    static let leanRadians: CGFloat = 15 * .pi / 180
    /// Gun node position on the deck (deck-local).
    static let centerY: CGFloat = 5
    static let centerZ: CGFloat = -6
    /// Gun bounding box in deck reference units, model bbox scaled and
    /// aimed muzzle-down: thickness across deck x, width across deck y,
    /// length along the (leaning) gun axis.
    static let halfThick: CGFloat = 5.2
    static let halfWidth: CGFloat = 25.7
    static let halfLength: CGFloat = 37.1
    /// Hole trim on the deck surface around where the muzzle enters it.
    static let slotWidth: CGFloat = 18
    static let slotHeight: CGFloat = 56

    func pose(selected: Bool) -> (y: CGFloat, z: CGFloat) {
        selected ? (Self.centerY + 1, Self.centerZ + 4) : (Self.centerY, Self.centerZ)
    }

    /// The eight corners of the docked gun's bounding box, leaned like the
    /// holster and tilted with the deck.
    func hitCorners(centerX: CGFloat, scale: CGFloat) -> [SIMD3<Float>] {
        let sinLean = CGFloat(sin(Self.leanRadians))
        let cosLean = CGFloat(cos(Self.leanRadians))
        var corners: [SIMD3<Float>] = []
        for sx in [-1, 1] as [CGFloat] {
            for sy in [-1, 1] as [CGFloat] {
                for sz in [-1, 1] as [CGFloat] {
                    // Gun-local corner, then the holster lean about the
                    // deck's horizontal axis (grip tips up-screen), then
                    // onto the deck.
                    let x = sx * Self.halfThick
                    let y = sy * Self.halfWidth + sz * Self.halfLength * sinLean
                    let z = sz * Self.halfLength * cosLean
                    let deck = SIMD3<Float>(
                        Float((x + centerX) * scale),
                        Float((y + Self.centerY) * scale),
                        Float((z + Self.centerZ) * scale)
                    )
                    corners.append(PanelProjection.tilted(deck))
                }
            }
        }
        return corners
    }

    @MainActor func makeNodes(from models: SelectorPropModels) -> SelectorPropNodes? {
        guard let gun = models.gun else { return nil }
        // Every material in the model glows, however deep its mesh sits.
        let glow = gun.childNodes { node, _ in node.geometry != nil }
            .flatMap { $0.geometry?.materials ?? [] }

        let slot = SCNNode(geometry: SCNBox(width: Self.slotWidth, height: Self.slotHeight, length: 1.5, chamferRadius: 5))
        slot.geometry?.materials = [PanelSceneBuilder.wellMaterial()]
        slot.position = SCNVector3(0, 3, -13.3)
        return SelectorPropNodes(prop: gun, glowMaterials: glow, fixtures: [slot])
    }

    /// Parses the shipped OBJ and wraps it for the holster hole: the axis
    /// node turns the model (which ships lying in the XY plane, muzzle at
    /// +X) muzzle-down, so the grip end points out of the deck toward the
    /// viewer; the lean node tips the grip up-screen against the panel.
    @MainActor fileprivate static func loadGunNode(from resources: Bundle) -> SCNNode? {
        guard let url = resources.url(forResource: "gun", withExtension: "obj"),
              let scene = try? SCNScene(url: url, options: nil),
              let mesh = scene.rootNode.childNodes.first(where: { $0.geometry != nil }) else {
            return nil
        }
        let container = SCNNode()
        container.scale = SCNVector3(scale, scale, scale)
        let lean = SCNNode()
        lean.eulerAngles = SCNVector3(-leanRadians, 0, 0)
        let axis = SCNNode()
        axis.eulerAngles = SCNVector3(0, CGFloat.pi / 2, 0)
        axis.addChildNode(mesh)
        lean.addChildNode(axis)
        container.addChildNode(lean)
        mesh.geometry?.materials.forEach { $0.isDoubleSided = true }
        return container
    }
}

// MARK: - Fight stick

/// Arcade fight stick: dark base plate, silver shaft, red ball top.
struct FightStickProp: DeckStandingProp {
    let restZ: CGFloat = -11
    let hitHalfWidth: CGFloat = 24
    let hitHalfHeight: CGFloat = 46

    @MainActor func makeNodes(from models: SelectorPropModels) -> SelectorPropNodes? {
        let container = SCNNode()
        let (base, baseMaterial) = PropMaterial.basePlate(width: 40, height: 40, length: 6)
        container.addChildNode(base)

        let shaftMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.75, alpha: 1), specular: 0.9)
        let shaft = PropMaterial.upright(SCNCylinder(radius: 2.5, height: 22), material: shaftMaterial)
        shaft.position = SCNVector3(0, 0, 3 + 11)
        container.addChildNode(shaft)

        let ballMaterial = PropMaterial.glowing(NSColor(calibratedRed: 0.85, green: 0.1, blue: 0.1, alpha: 1), specular: 0.6)
        let ball = SCNNode(geometry: SCNSphere(radius: 6))
        ball.geometry?.materials = [ballMaterial]
        ball.position = SCNVector3(0, 0, 3 + 11 + 11 + 4)
        container.addChildNode(ball)

        return SelectorPropNodes(prop: container, glowMaterials: [baseMaterial, shaftMaterial, ballMaterial], fixtures: [])
    }
}

// MARK: - Gamepad

/// Gamepad lying flat: rounded body, crossed d-pad, two face buttons.
struct GamepadProp: DeckStandingProp {
    let restZ: CGFloat = -12
    let hitHalfWidth: CGFloat = 32
    let hitHalfHeight: CGFloat = 24

    @MainActor func makeNodes(from models: SelectorPropModels) -> SelectorPropNodes? {
        let container = SCNNode()

        let bodyMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.22, alpha: 1), specular: 0.4)
        let body = SCNNode(geometry: SCNBox(width: 56, height: 24, length: 5, chamferRadius: 8))
        body.geometry?.materials = [bodyMaterial]
        container.addChildNode(body)

        let accentMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.1, alpha: 1), specular: 0.2)
        for (width, height) in [(3.5, 13.0), (13.0, 3.5)] as [(CGFloat, CGFloat)] {
            let arm = SCNNode(geometry: SCNBox(width: width, height: height, length: 1.5, chamferRadius: 1))
            arm.geometry?.materials = [accentMaterial]
            arm.position = SCNVector3(-16, 0, 2.5)
            container.addChildNode(arm)
        }
        for y in [6, -6] as [CGFloat] {
            let button = PropMaterial.upright(SCNCylinder(radius: 2.5, height: 1.5), material: accentMaterial)
            button.position = SCNVector3(14, y, 2.5)
            container.addChildNode(button)
        }

        return SelectorPropNodes(prop: container, glowMaterials: [bodyMaterial, accentMaterial], fixtures: [])
    }
}

// MARK: - Driving wheel

/// Racing wheel on a short steering column: three-spoke rim with a hub,
/// its face leaning back toward the viewer like a dashboard wheel.
struct DrivingWheelProp: DeckStandingProp {
    let restZ: CGFloat = -12
    let hitHalfWidth: CGFloat = 28
    let hitHalfHeight: CGFloat = 28
    /// Rim ring radius and tube radius.
    static let radius: CGFloat = 24
    static let pipeRadius: CGFloat = 3.2
    /// How far the wheel face leans back from the deck plane.
    static let leanRadians: CGFloat = 20 * .pi / 180

    @MainActor func makeNodes(from models: SelectorPropModels) -> SelectorPropNodes? {
        let container = SCNNode()
        let (base, baseMaterial) = PropMaterial.basePlate(width: 22, height: 22, length: 4)
        container.addChildNode(base)

        let columnMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.6, alpha: 1), specular: 0.9)
        let column = PropMaterial.upright(SCNCylinder(radius: 3, height: 10), material: columnMaterial)
        column.position = SCNVector3(0, 0, 2 + 5)
        container.addChildNode(column)

        // Built in its own XY plane (face toward +Z), then leaned back
        // about X so the face turns up toward the camera.
        let wheel = SCNNode()
        wheel.eulerAngles = SCNVector3(-Self.leanRadians, 0, 0)
        wheel.position = SCNVector3(0, 0, 2 + 10 + Self.pipeRadius)
        container.addChildNode(wheel)

        let rimMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.12, alpha: 1), specular: 0.5)
        // SCNTorus rings the Y axis; tip it so the ring lies in XY.
        let rim = PropMaterial.upright(SCNTorus(ringRadius: Self.radius, pipeRadius: Self.pipeRadius), material: rimMaterial)
        wheel.addChildNode(rim)

        let spokeMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.7, alpha: 1), specular: 0.9)
        // Three spokes: left, right, and down, like a racing wheel.
        for angle in [0, CGFloat.pi, -CGFloat.pi / 2] {
            let spoke = SCNNode(geometry: SCNBox(width: Self.radius, height: 4, length: 2, chamferRadius: 1))
            spoke.geometry?.materials = [spokeMaterial]
            spoke.eulerAngles = SCNVector3(0, 0, angle)
            spoke.position = SCNVector3(cos(angle) * Self.radius / 2, sin(angle) * Self.radius / 2, 0)
            wheel.addChildNode(spoke)
        }

        let hub = PropMaterial.upright(SCNCylinder(radius: 6, height: 3), material: rimMaterial)
        hub.position = SCNVector3(0, 0, 0.5)
        wheel.addChildNode(hub)

        return SelectorPropNodes(
            prop: container,
            glowMaterials: [baseMaterial, columnMaterial, rimMaterial, spokeMaterial],
            fixtures: []
        )
    }
}

// MARK: - Flight stick

/// Analog flight stick: square base with a rubber boot, a thick grip
/// leaning back toward the viewer, a trigger on its front and a red thumb
/// button on the hat.
struct FlightStickProp: DeckStandingProp {
    let restZ: CGFloat = -11
    let hitHalfWidth: CGFloat = 24
    let hitHalfHeight: CGFloat = 44
    /// Grip lean away from the deck normal, top tipped up-screen.
    static let gripLeanRadians: CGFloat = 12 * .pi / 180
    static let gripHeight: CGFloat = 26

    @MainActor func makeNodes(from models: SelectorPropModels) -> SelectorPropNodes? {
        let container = SCNNode()
        let (base, baseMaterial) = PropMaterial.basePlate(width: 36, height: 36, length: 6)
        container.addChildNode(base)

        let bootMaterial = PropMaterial.matte(NSColor(calibratedWhite: 0.06, alpha: 1), specular: 0.1)
        let boot = PropMaterial.upright(SCNCone(topRadius: 4, bottomRadius: 10, height: 6), material: bootMaterial)
        boot.position = SCNVector3(0, 0, 3 + 3)
        container.addChildNode(boot)

        // Grip group pivots at the boot top; its children rise along +z.
        let grip = SCNNode()
        grip.eulerAngles = SCNVector3(-Self.gripLeanRadians, 0, 0)
        grip.position = SCNVector3(0, 0, 3 + 6)
        container.addChildNode(grip)

        let gripMaterial = PropMaterial.glowing(NSColor(calibratedWhite: 0.16, alpha: 1), specular: 0.35)
        let shaft = PropMaterial.upright(SCNCapsule(capRadius: 4.5, height: Self.gripHeight), material: gripMaterial)
        shaft.position = SCNVector3(0, 0, Self.gripHeight / 2)
        grip.addChildNode(shaft)

        let hat = SCNNode(geometry: SCNBox(width: 12, height: 10, length: 6, chamferRadius: 3))
        hat.geometry?.materials = [gripMaterial]
        hat.position = SCNVector3(0, 1.5, Self.gripHeight - 1)
        grip.addChildNode(hat)

        let accentMaterial = PropMaterial.glowing(NSColor(calibratedRed: 0.85, green: 0.1, blue: 0.1, alpha: 1), specular: 0.6)
        let thumbButton = PropMaterial.upright(SCNCylinder(radius: 2.2, height: 2), material: accentMaterial)
        thumbButton.position = SCNVector3(-2.5, 2.5, Self.gripHeight + 2.5)
        grip.addChildNode(thumbButton)

        // Trigger on the grip's front face (toward the viewer, -y).
        let trigger = SCNNode(geometry: SCNBox(width: 3, height: 3, length: 7, chamferRadius: 1))
        trigger.geometry?.materials = [accentMaterial]
        trigger.position = SCNVector3(0, -5, Self.gripHeight - 7)
        grip.addChildNode(trigger)

        return SelectorPropNodes(
            prop: container,
            glowMaterials: [baseMaterial, gripMaterial, accentMaterial],
            fixtures: []
        )
    }
}
