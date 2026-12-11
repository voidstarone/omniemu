import AppKit
import SceneKit

/// Stateless factories for the cabinet panel's SceneKit furniture:
/// materials, painted labels, and socket wells. Docked controller props
/// build themselves (`SelectorProp`). `CabinetPanelSceneView` owns the
/// node graph, placement, and animation state; everything here just
/// builds detached nodes in deck reference units (see `PanelGeometry`).
@MainActor
enum PanelSceneBuilder {
    /// Emission colour of pressed buttons and selected props.
    static let glowColor = NSColor(calibratedRed: 1.0, green: 0.75, blue: 0.3, alpha: 1)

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
        case .insertCoin:
            // The coin slot builds its own strip (`CoinSlotNode`).
            width = PanelGeometry.coinStripWidth
            height = PanelGeometry.coinStripHeight
        }
        let node = SCNNode(geometry: SCNBox(width: width, height: height, length: 10, chamferRadius: 5))
        node.geometry?.materials = [wellMaterial()]
        node.position = SCNVector3(position.x, position.y, -9)
        return node
    }
}
