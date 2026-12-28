import AppKit

/// The night sky behind every screen of the setup assistant, with stars
/// flying towards the viewer.
@MainActor
final class SetupBackdropView: NSView {
    private let sky = CAGradientLayer()
    private let stars = CAEmitterLayer()

    /// - Parameter isAnimated: False leaves the stars out.
    init(isAnimated: Bool) {
        super.init(frame: .zero)
        wantsLayer = true
        sky.type = .radial
        sky.colors = [
            NSColor(red: 0.13, green: 0.16, blue: 0.36, alpha: 1).cgColor,
            NSColor(red: 0.02, green: 0.02, blue: 0.07, alpha: 1).cgColor,
        ]
        sky.startPoint = CGPoint(x: 0.5, y: 0.5)
        sky.endPoint = CGPoint(x: 1.1, y: 1.2)
        layer?.addSublayer(sky)
        if isAnimated { addStars() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func addStars() {
        let star = CAEmitterCell()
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
        stars.renderMode = .additive
        stars.emitterCells = [star]
        // The sky is full from the start.
        stars.beginTime = CACurrentMediaTime() - Double(star.lifetime)
        layer?.addSublayer(stars)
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
