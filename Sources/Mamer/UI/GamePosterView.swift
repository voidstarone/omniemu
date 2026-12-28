import AppKit
import QuartzCore

/// Artwork box of a grid tile. Draws the box art at its own aspect ratio,
/// bottom-aligned and centred, with rounded corners and a soft shadow; the
/// selection ring and the favorite star follow the drawn artwork rather
/// than the box, so they hug covers of any shape.
@MainActor
final class GamePosterView: NSView {
    private let shadowLayer = CALayer()
    private let imageLayer = CALayer()
    private let selectionLayer = CAShapeLayer()
    private let starLabel = NSTextField(labelWithString: "★")
    /// Queued / updating mark over the artwork during a library scan.
    private let workOverlay = GameTileWorkOverlayView()

    var image: NSImage? {
        didSet {
            imageLayer.contents = image
            imageLayer.backgroundColor = image == nil ? Self.placeholderColor : nil
            needsLayout = true
        }
    }

    var isSelected = false {
        didSet { selectionLayer.isHidden = !isSelected }
    }

    var showsFavorite = false {
        didSet { starLabel.isHidden = !showsFavorite }
    }

    var cornerRadius: CGFloat = 5 {
        didSet { needsLayout = true }
    }

    /// Where the artwork is drawn.
    var artworkFrame: NSRect { imageLayer.frame }

    var workState: GameWorkState? { workOverlay.state }

    /// Marks the artwork as waiting for or going through metadata work;
    /// nil when the game is ready.
    func setWorkState(_ state: GameWorkState?, animated: Bool, reducesMotion: Bool) {
        workOverlay.setState(state, animated: animated, reducesMotion: reducesMotion)
    }

    /// Larger overlay contents for big (cabinet) tiles.
    var usesLargeOverlay: Bool {
        get { workOverlay.isLarge }
        set { workOverlay.isLarge = newValue }
    }

    var badgeFontSize: CGFloat = 13 {
        didSet {
            starLabel.font = .systemFont(ofSize: badgeFontSize, weight: .bold)
        }
    }

    private static let placeholderColor = NSColor(calibratedWhite: 0.16, alpha: 1).cgColor
    private static let selectionWidth: CGFloat = 3
    private static let badgeInset: CGFloat = 4

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.55
        shadowLayer.shadowRadius = 6
        shadowLayer.shadowOffset = CGSize(width: 0, height: -2)
        layer?.addSublayer(shadowLayer)

        imageLayer.contentsGravity = .resize
        imageLayer.masksToBounds = true
        imageLayer.backgroundColor = Self.placeholderColor
        layer?.addSublayer(imageLayer)

        selectionLayer.fillColor = nil
        selectionLayer.lineWidth = Self.selectionWidth
        selectionLayer.isHidden = true
        layer?.addSublayer(selectionLayer)

        // Below the star, so it stays readable.
        addSubview(workOverlay)

        // The star sits on the artwork, so a shadow keeps it legible on
        // light covers.
        let badgeShadow = NSShadow()
        badgeShadow.shadowColor = NSColor.black.withAlphaComponent(0.8)
        badgeShadow.shadowBlurRadius = 3
        badgeShadow.shadowOffset = .zero
        starLabel.shadow = badgeShadow
        starLabel.isHidden = true
        addSubview(starLabel)
        starLabel.textColor = .systemYellow
        badgeFontSize = 13
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func layout() {
        super.layout()
        // Leave room at the sides and top for the selection ring; below,
        // the caption gap absorbs it.
        let ringRoom: CGFloat = Self.selectionWidth + 1
        var box = bounds.insetBy(dx: ringRoom, dy: 0)
        box.size.height -= ringRoom
        let art = PosterGeometry.fittedRect(imageSize: image?.size, in: box)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = art
        imageLayer.cornerRadius = cornerRadius
        shadowLayer.frame = art
        shadowLayer.shadowPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: art.size),
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )
        // The ring sits just outside the artwork so it never covers it.
        let ringOutset: CGFloat = Self.selectionWidth / 2 + 1
        let ringRect = art.insetBy(dx: -ringOutset, dy: -ringOutset)
        let ringRadius: CGFloat = cornerRadius + ringOutset
        selectionLayer.path = CGPath(
            roundedRect: ringRect,
            cornerWidth: ringRadius,
            cornerHeight: ringRadius,
            transform: nil
        )
        selectionLayer.strokeColor = NSColor.controlAccentColor.cgColor
        CATransaction.commit()

        workOverlay.frame = art
        workOverlay.cornerRadius = cornerRadius
        layoutStar(on: art)
    }

    /// In the artwork's top-right corner.
    private func layoutStar(on art: CGRect) {
        starLabel.sizeToFit()
        starLabel.setFrameOrigin(NSPoint(
            x: art.maxX - starLabel.frame.width - Self.badgeInset,
            y: art.maxY - starLabel.frame.height - Self.badgeInset / 2
        ))
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }
}
