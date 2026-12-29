import AppKit

/// The sky behind every screen of the setup assistant, with stars flying
/// towards the viewer. It is night when OmniEmu is dark and day when it is light.
@MainActor
final class SetupBackdropView: NSView {
    private struct Sky {
        let middle: NSColor
        let edge: NSColor
        let star: NSColor
        let starMode: CAEmitterLayerRenderMode

        static let night = Sky(
            middle: NSColor(red: 0.13, green: 0.16, blue: 0.36, alpha: 1), edge: NSColor(red: 0.02, green: 0.02, blue: 0.07, alpha: 1),
            star: .white, starMode: .additive
        )
        static let day = Sky(
            middle: NSColor(red: 0.95, green: 0.97, blue: 1, alpha: 1), edge: NSColor(red: 0.66, green: 0.77, blue: 0.95, alpha: 1),
            star: NSColor(red: 0.36, green: 0.52, blue: 0.86, alpha: 1), starMode: .unordered
        )
    }

    private static let starName = "star"

    private let sky = CAGradientLayer()
    private let stars = CAEmitterLayer()

    /// - Parameter isAnimated: False leaves the stars out.
    init(isAnimated: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        sky.type = .radial
        sky.startPoint = CGPoint(x: 0.5, y: 0.5)
        sky.endPoint = CGPoint(x: 1.1, y: 1.2)
        layer?.addSublayer(sky)
        if isAnimated { addStars() }
        applySky()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func addStars() {
        let star = CAEmitterCell()
        star.name = Self.starName
        star.contents = Self.dot
        star.birthRate = 45
        star.lifetime = 9
        star.velocity = 25
        star.velocityRange = 20
        star.emissionRange = 2 * .pi
        star.scale = 0.04
        star.scaleRange = 0.03
        star.scaleSpeed = 0.02
        star.alphaRange = 0.5
        star.alphaSpeed = 0.1
        stars.emitterShape = .rectangle
        stars.emitterMode = .surface
        stars.emitterCells = [star]
        // The sky is full from the start.
        stars.beginTime = CACurrentMediaTime() - Double(star.lifetime)
        layer?.addSublayer(stars)
    }

    private func applySky() {
        let look = effectiveAppearance.isDark ? Sky.night : .day
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sky.colors = [look.middle.cgColor, look.edge.cgColor]
        stars.renderMode = look.starMode
        stars.setValue(look.star.cgColor, forKeyPath: "emitterCells.\(Self.starName).color")
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySky()
    }

    private static let dot: CGImage? = {
        let side = 16
        let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context?.fillEllipse(in: CGRect(x: 0, y: 0, width: side, height: side))
        return context?.makeImage()
    }()

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sky.frame = bounds
        stars.frame = bounds
        stars.emitterPosition = CGPoint(x: bounds.midX, y: bounds.midY)
        stars.emitterSize = bounds.size
        CATransaction.commit()
    }
}
