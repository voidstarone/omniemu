import AppKit
import SceneKit

/// The coin mechanism on the controls deck: a painted strip carrying a
/// metal slot plate, a two-digit seven-segment credit counter next to it
/// and the INSERT COIN legend, plus the yellow plastic token that flips into the slot when a
/// coin is inserted.
///
/// Owns its nodes and animation state; `CabinetPanelSceneView` mounts
/// `node` on the deck and forwards coin events. Everything is authored in
/// deck-local reference units around the strip's center (see
/// `PanelGeometry`).
@MainActor
final class CoinSlotNode {
    /// Strip, plate, legend and counter, centered on the strip.
    let node = SCNNode()

    /// Credits the counter currently shows.
    private(set) var displayedCredits = 0

    private let slotGlow: SCNMaterial
    private let counter = SevenSegmentDisplayNode(digits: 2)
    /// Bumped whenever the counter is set outright, so tokens still in
    /// the air cannot overwrite it with a stale count when they land.
    private var generation = 0

    /// Deck-local z of the strip's top face, where the legend is painted.
    private static let stripTopZ: CGFloat = -12.5
    /// Slot plate center along the strip.
    private static let slotX: CGFloat = -PanelGeometry.coinStripWidth / 2 + 17
    /// Credit counter center, right beside the slot plate.
    private static let counterX: CGFloat = slotX + 15 + SevenSegmentDisplayNode.size(digits: 2).width / 2
    /// Legend center, in the room right of the counter.
    private static let legendX: CGFloat = 32

    init() {
        let strip = SCNNode(geometry: SCNBox(
            width: PanelGeometry.coinStripWidth,
            height: PanelGeometry.coinStripHeight,
            length: 1.5,
            chamferRadius: 3
        ))
        let stripMaterial = SCNMaterial()
        stripMaterial.diffuse.contents = NSColor(calibratedWhite: 0.05, alpha: 1)
        strip.geometry?.materials = [stripMaterial]
        strip.position = SCNVector3(0, 0, Self.stripTopZ - 0.75)
        node.addChildNode(strip)

        // Brushed-metal plate with the slot cut into it.
        let plate = SCNNode(geometry: SCNBox(width: 20, height: 28, length: 1.2, chamferRadius: 2.5))
        let plateMaterial = SCNMaterial()
        plateMaterial.diffuse.contents = NSColor(calibratedWhite: 0.42, alpha: 1)
        plateMaterial.specular.contents = NSColor(calibratedWhite: 0.9, alpha: 1)
        plate.geometry?.materials = [plateMaterial]
        plate.position = SCNVector3(Self.slotX, 0, Self.stripTopZ + 0.4)
        node.addChildNode(plate)

        // The slot itself: a dark recess that lights up as a coin drops.
        let glow = SCNMaterial()
        glow.diffuse.contents = NSColor(calibratedWhite: 0.01, alpha: 1)
        glow.emission.contents = PanelSceneBuilder.glowColor
        glow.emission.intensity = 0
        glow.lightingModel = .constant
        slotGlow = glow
        let slot = SCNNode(geometry: SCNBox(
            width: CoinToken.thickness + 1.4,
            height: CoinToken.radius * 2 + 2,
            length: 0.4,
            chamferRadius: 0.2
        ))
        slot.geometry?.materials = [glow]
        slot.position = SCNVector3(Self.slotX, 0, Self.stripTopZ + 1.05)
        node.addChildNode(slot)

        let legend = Self.centeredLabel(
            String(localized: "INSERT COIN"),
            size: 9,
            color: NSColor(calibratedWhite: 0.55, alpha: 1),
            weight: .semibold
        )
        legend.position = SCNVector3(Self.legendX, 0, Self.stripTopZ)
        node.addChildNode(legend)

        counter.node.position = SCNVector3(Self.counterX, 0, Self.stripTopZ + 0.4)
        node.addChildNode(counter.node)
    }

    // MARK: - Counter

    /// Shows `credits` on the counter right away (a launch spent the
    /// coins, or the panel was remounted). Tokens still in the air no
    /// longer update the counter when they land.
    func setCredits(_ credits: Int) {
        generation += 1
        displayedCredits = credits
        counter.show(displayedCredits)
    }

    /// `PanelSceneBuilder.labelNode` offsets the text so its middle sits at
    /// its parent's origin; wrapping it keeps that offset when positioned.
    private static func centeredLabel(_ string: String, size: CGFloat, color: NSColor, weight: NSFont.Weight) -> SCNNode {
        let holder = SCNNode()
        holder.addChildNode(PanelSceneBuilder.labelNode(string, size: size, color: color, weight: weight))
        return holder
    }

    // MARK: - Coin animation

    /// Tosses a token into the slot. The counter ticks over to `credits`
    /// a moment after the token disappears into the slot — the time a
    /// real coin takes to fall through the mechanism onto its switch.
    func insertCoin(showing credits: Int) {
        let launchGeneration = generation

        // The carrier flies the path; the tumbler spins the token about
        // the deck's vertical axis. A token face-on to the viewer turned
        // a quarter past whole turns ends edge-on, lined up with the slot.
        let carrier = SCNNode()
        let tumbler = SCNNode()
        tumbler.addChildNode(CoinToken.makeNode())
        carrier.addChildNode(tumbler)
        carrier.position = SCNVector3(Self.slotX + 34, -6, 46)
        carrier.scale = SCNVector3(0.3, 0.3, 0.3)
        carrier.opacity = 0
        node.addChildNode(carrier)

        let hover = SCNVector3(Self.slotX, 0, Self.stripTopZ + CoinToken.radius + 6)
        let sunk = SCNVector3(Self.slotX, 0, Self.stripTopZ - CoinToken.radius - 4)

        let toss = SCNAction.group([
            .move(to: hover, duration: Self.tossDuration),
            .scale(to: 1, duration: Self.tossDuration * 0.5),
            .fadeIn(duration: 0.08),
        ])
        toss.timingMode = .easeOut
        let tumble = SCNAction.rotateBy(x: 0, y: .pi * 2.5, z: 0, duration: Self.tossDuration)
        tumble.timingMode = .easeOut
        tumbler.runAction(tumble)

        let drop = SCNAction.move(to: sunk, duration: Self.dropDuration)
        drop.timingMode = .easeIn

        carrier.runAction(.sequence([
            toss,
            .wait(duration: 0.07),
            .run { [weak self] _ in
                Task { @MainActor in self?.flashSlot() }
            },
            drop,
            .wait(duration: Self.counterDelay),
            .run { [weak self] _ in
                Task { @MainActor in self?.coinLanded(credits: credits, generation: launchGeneration) }
            },
            .removeFromParentNode(),
        ]))
    }

    private static let tossDuration: TimeInterval = 0.5
    private static let dropDuration: TimeInterval = 0.2
    /// From the token vanishing into the slot to the counter ticking.
    private static let counterDelay: TimeInterval = 0.4

    private func coinLanded(credits: Int, generation launchGeneration: Int) {
        guard launchGeneration == generation else { return }
        displayedCredits = credits
        counter.show(displayedCredits)
    }

    /// Lights the slot as the coin goes in, then lets it fade.
    private func flashSlot() {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.05
        slotGlow.emission.intensity = 1.6
        SCNTransaction.completionBlock = { [slotGlow] in
            Task { @MainActor in
                SCNTransaction.begin()
                SCNTransaction.animationDuration = 0.45
                slotGlow.emission.intensity = 0
                SCNTransaction.commit()
            }
        }
        SCNTransaction.commit()
    }
}

/// The arcade token: a chunky yellow plastic disc with a raised rim and a
/// star moulded into both faces. Built face-on to the viewer (faces along
/// the deck's z axis).
@MainActor
enum CoinToken {
    static let radius: CGFloat = 11
    static let thickness: CGFloat = 2.4

    static func makeNode() -> SCNNode {
        // SCNCylinder's axis is y; the holder turns the faces toward +z.
        let token = SCNNode()
        token.eulerAngles = SCNVector3(CGFloat.pi / 2, 0, 0)

        let body = SCNNode(geometry: SCNCylinder(radius: radius, height: thickness))
        body.geometry?.materials = [plastic(NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.04, alpha: 1))]
        token.addChildNode(body)

        let rim = SCNNode(geometry: SCNTube(innerRadius: radius - 1.9, outerRadius: radius, height: thickness + 1))
        rim.geometry?.materials = [plastic(NSColor(calibratedRed: 1.0, green: 0.70, blue: 0.02, alpha: 1))]
        token.addChildNode(rim)

        let starMaterial = plastic(NSColor(calibratedRed: 1.0, green: 0.52, blue: 0.04, alpha: 1))
        for side: CGFloat in [1, -1] {
            let star = SCNShape(path: starPath(outerRadius: radius * 0.62, innerRadius: radius * 0.27), extrusionDepth: 0.7)
            star.materials = [starMaterial]
            let node = SCNNode(geometry: star)
            // The shape extrudes along its z; lay it on the cylinder cap.
            node.eulerAngles = SCNVector3(-side * CGFloat.pi / 2, 0, 0)
            node.position = SCNVector3(0, side * (thickness / 2 + 0.2), 0)
            token.addChildNode(node)
        }

        let holder = SCNNode()
        holder.addChildNode(token)
        return holder
    }

    /// Glossy toy plastic: saturated colour, a hard white highlight, and a
    /// touch of self-colour so it stays bright against the dark deck.
    private static func plastic(_ color: NSColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = color
        material.specular.contents = NSColor(calibratedWhite: 1, alpha: 1)
        material.shininess = 0.6
        material.emission.contents = color
        material.emission.intensity = 0.3
        return material
    }

    private static func starPath(outerRadius: CGFloat, innerRadius: CGFloat) -> NSBezierPath {
        let path = NSBezierPath()
        for index in 0..<10 {
            let radius = index.isMultiple(of: 2) ? outerRadius : innerRadius
            let angle = CGFloat.pi / 2 + CGFloat(index) * .pi / 5
            let point = NSPoint(x: cos(angle) * radius, y: sin(angle) * radius)
            if index == 0 {
                path.move(to: point)
            } else {
                path.line(to: point)
            }
        }
        path.close()
        return path
    }
}
