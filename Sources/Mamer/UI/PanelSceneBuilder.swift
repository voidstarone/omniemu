import AppKit
import SceneKit

/// Stateless factories for the cabinet panel's SceneKit furniture:
/// materials, painted labels, socket wells, and the docked controller
/// props. `CabinetPanelSceneView` owns the node graph, placement, and
/// animation state; everything here just builds detached nodes in deck
/// reference units (see `PanelGeometry`).
@MainActor
enum PanelSceneBuilder {
    /// Emission colour of pressed buttons and selected props.
    static let glowColor = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1)

    /// Loaded once and re-parented on every selector mount. Loading parses
    /// the shipped OBJ, so the first mount pays a short one-time hitch.
    static let sharedGunNode: SCNNode? = loadGunNode()

    // MARK: - Materials

    static func wellMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = NSColor(calibratedWhite: 0.03, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: 0.05, alpha: 1)
        return material
    }

    static func buttonMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = NSColor(calibratedRed: 0.34, green: 0.3, blue: 0.19, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: 0.45, alpha: 1)
        material.emission.contents = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1)
        material.emission.intensity = 0.45
        return material
    }

    static func plateMaterial() -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = NSColor(calibratedRed: 0.10, green: 0.07, blue: 0.05, alpha: 1)
        material.specular.contents = NSColor(calibratedWhite: 0.2, alpha: 1)
        return material
    }

    // MARK: - Deck furniture

    /// Flat painted-style text lying in the deck plane; the node's origin
    /// is the string's center, so parents position by the text's middle.
    static func labelNode(_ string: String, size: CGFloat, color: NSColor, weight: NSFont.Weight) -> SCNNode {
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

    /// Dark socket sunk into the painted deck behind a button; the button
    /// sits in it and presses deeper into it. Slightly larger than the
    /// button so a dark rim shows around it, reading as recessed. The
    /// painted bezel deck is the panel surface itself.
    static func well(for control: CabinetBezelView.PanelControl, position: SCNVector3) -> SCNNode {
        let reference = PanelGeometry.referencePanelHeight
        let width: CGFloat
        let height: CGFloat
        switch control {
        case .dPad:
            width = reference * PanelGeometry.armWidthFraction + 12
            height = reference * PanelGeometry.armLengthFraction + 12
        case .scroll:
            width = reference * PanelGeometry.arrowWidthFraction + 12
            height = reference * PanelGeometry.arrowHeightFraction + 12
        case .select:
            // The select button builds its own circular well.
            width = PanelGeometry.selectRadius * 2 + 12
            height = PanelGeometry.selectRadius * 2 + 12
        case .swapPanel:
            width = PanelGeometry.swapWidth + 12
            height = PanelGeometry.swapHeight + 12
        }
        let node = SCNNode(geometry: SCNBox(width: width, height: height, length: 10, chamferRadius: 5))
        node.geometry?.materials = [wellMaterial()]
        node.position = SCNVector3(position.x, position.y, -9)
        return node
    }

    // MARK: - Docked controller props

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
        container.scale = SCNVector3(PanelGeometry.gunScale, PanelGeometry.gunScale, PanelGeometry.gunScale)
        let lean = SCNNode()
        lean.eulerAngles = SCNVector3(-PanelGeometry.gunLeanRadians, 0, 0)
        let axis = SCNNode()
        axis.eulerAngles = SCNVector3(0, CGFloat.pi / 2, 0)
        axis.addChildNode(mesh)
        lean.addChildNode(axis)
        container.addChildNode(lean)
        mesh.geometry?.materials.forEach { $0.isDoubleSided = true }
        return container
    }

    /// Primitive fight stick: dark base plate, silver shaft, red ball top.
    /// Returns the prop and its glow-able materials.
    static func fightStickProp() -> (SCNNode, [SCNMaterial]) {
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
        shaftMaterial.emission.contents = glowColor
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
        ballMaterial.emission.contents = glowColor
        ballMaterial.emission.intensity = 0
        let ball = SCNNode(geometry: SCNSphere(radius: 6))
        ball.geometry?.materials = [ballMaterial]
        ball.position = SCNVector3(0, 0, 3 + 11 + 11 + 4)
        container.addChildNode(ball)

        return (container, [baseMaterial, shaftMaterial, ballMaterial])
    }

    /// Primitive gamepad: rounded body, crossed d-pad, two face buttons.
    /// Returns the prop and its glow-able materials.
    static func gamepadProp() -> (SCNNode, [SCNMaterial]) {
        let container = SCNNode()

        let bodyMaterial = SCNMaterial()
        bodyMaterial.diffuse.contents = NSColor(calibratedWhite: 0.22, alpha: 1)
        bodyMaterial.specular.contents = NSColor(calibratedWhite: 0.4, alpha: 1)
        bodyMaterial.emission.contents = glowColor
        bodyMaterial.emission.intensity = 0
        let body = SCNNode(geometry: SCNBox(width: 56, height: 24, length: 5, chamferRadius: 8))
        body.geometry?.materials = [bodyMaterial]
        body.position = SCNVector3(0, 0, 0)
        container.addChildNode(body)

        let accentMaterial = SCNMaterial()
        accentMaterial.diffuse.contents = NSColor(calibratedWhite: 0.1, alpha: 1)
        accentMaterial.specular.contents = NSColor(calibratedWhite: 0.2, alpha: 1)
        accentMaterial.emission.contents = glowColor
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
}
