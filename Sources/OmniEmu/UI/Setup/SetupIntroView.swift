import AppKit

/// The logo that opens the setup assistant. A click or any key skips it.
@MainActor
final class SetupIntroView: NSView {
    var onSkip: (() -> Void)?

    private let logo = NSStackView()

    init(icon: NSImage?) {
        super.init(frame: .zero)
        let image = NSImageView(image: icon ?? NSImage())
        image.imageScaling = .scaleProportionallyUpOrDown
        let name = NSTextField(labelWithString: "OmniEmu")
        name.font = .systemFont(ofSize: 54, weight: .heavy)
        name.textColor = SetupColors.productName
        logo.setViews([image, name], in: .center)
        logo.orientation = .vertical
        logo.spacing = 12
        logo.wantsLayer = true
        logo.translatesAutoresizingMaskIntoConstraints = false
        addSubview(logo)
        NSLayoutConstraint.activate([
            image.widthAnchor.constraint(equalToConstant: 190),
            image.heightAnchor.constraint(equalToConstant: 190),
            logo.centerXAnchor.constraint(equalTo: centerXAnchor),
            logo.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    /// Has the logo come out of the distance.
    func play(over duration: TimeInterval) {
        layoutSubtreeIfNeeded()
        guard let layer = logo.layer else { return }
        let middle = CGPoint(x: logo.bounds.midX, y: logo.bounds.midY)
        var far = CATransform3DMakeTranslation(middle.x, middle.y, 0)
        far = CATransform3DScale(far, 0.05, 0.05, 1)
        far = CATransform3DTranslate(far, -middle.x, -middle.y, 0)
        let approach = CABasicAnimation(keyPath: "transform")
        approach.fromValue = far
        approach.toValue = CATransform3DIdentity
        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        let both = CAAnimationGroup()
        both.animations = [approach, appear]
        both.duration = duration
        both.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(both, forKey: "approach")
    }

    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) { onSkip?() }
    override func keyDown(with event: NSEvent) { onSkip?() }
}
