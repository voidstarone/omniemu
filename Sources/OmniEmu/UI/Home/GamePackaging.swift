import CoreGraphics

/// What a game was sold in, measured off the real thing. Pure. Lengths are
/// fractions of the height of the printed cover, unless they say otherwise.
struct GamePackaging: Hashable {
    enum Kind: Hashable {
        /// Only the picture.
        case bare
        /// Printed card.
        case carton
        /// A CD case: the booklet beside a dark hinge, under clear plastic.
        case jewelCase
        /// A DVD case: a sleeve around a moulded shell.
        case keepCase
        /// Like a DVD case but lower, pale, and rounded at every corner.
        case blurayCase
        /// Thick and soft like the case of a video tape: a sleeve in a pocket of
        /// film around it.
        case clamshell

        /// Its sleeve goes round the spine from the front to the back.
        var isSleeved: Bool { self == .keepCase || self == .blurayCase || self == .clamshell }
    }

    enum Plastic: Hashable {
        case black, white, clear, green, blue
        /// Clear, but milky: pale whatever is behind it.
        case frosted
    }

    /// What shows of the packaging around a picture.
    struct Margins: Hashable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }

    /// Raised out of the plastic above a sleeve that ends below the top.
    struct Embossing: Hashable {
        /// On the left, under the mark of the disc.
        var format: String
        /// On the right.
        var console: String
    }

    var kind: Kind
    var plastic = Plastic.black
    var front = Margins()
    /// As seen from behind.
    var back = Margins()
    /// Per height of the whole; nil takes it from the scan of the spine.
    var depth: CGFloat?
    /// Pressed into the hinge.
    var hingeText: String?
    var embossing: Embossing?
    /// Of the whole, seen from the front, where all four corners are round.
    var cornerRadius: CGFloat = 0
    /// Width per height of the covers that belong in it. One of another
    /// shape is not from such a case: a longbox, or a screenshot standing in.
    var coverAspects: ClosedRange<CGFloat> = 0 ... .infinity

    /// Degrees a box is turned by to show its spine.
    static let restingYaw: Double = 28

    /// How much of a DVD case's height its opening is set back for.
    static let thumbRecess: CGFloat = 0.38

    private static let sleeveAspects: ClosedRange<CGFloat> = 0.55 ... 0.82

    static let bare = GamePackaging(kind: .bare)
    static let carton = GamePackaging(kind: .carton)

    /// 142 by 125 mm, 10 deep, around a booklet of 120 by 120.
    static func jewelCase(hingeText: String? = nil) -> GamePackaging {
        GamePackaging(
            kind: .jewelCase,
            front: Margins(top: 0.021, left: 0.135, bottom: 0.021, right: 0.028),
            back: Margins(top: 0.021, left: 0.028, bottom: 0.021, right: 0.028),
            depth: 0.08, hingeText: hingeText, coverAspects: 0.88 ... 1.12
        )
    }

    /// 135 by 190 mm. The sleeve of 183 goes round the spine without a gap,
    /// so the shell shows on the other three sides only.
    static func keepCase(_ plastic: Plastic) -> GamePackaging {
        GamePackaging(
            kind: .keepCase, plastic: plastic,
            front: Margins(top: 0.019, left: 0, bottom: 0.019, right: 0.016),
            back: Margins(top: 0.019, left: 0.016, bottom: 0.019, right: 0),
            depth: 0.079, coverAspects: sleeveAspects
        )
    }

    /// PlayStation 3 games came in a Blu-ray case: 135 by 171 mm, 14 deep,
    /// around a sleeve of only 149, with raised marks above it.
    static let blurayCase = GamePackaging(
        kind: .blurayCase, plastic: .frosted,
        front: Margins(top: 0.106, left: 0, bottom: 0.036, right: 0.032),
        back: Margins(top: 0.106, left: 0.032, bottom: 0.036, right: 0),
        depth: 0.082, embossing: Embossing(format: "Blu-ray Disc", console: "PLAYSTATION 3"), cornerRadius: 0.035, coverAspects: 0.68 ... 0.95
    )

    /// About 187 by 26 mm, the depth as the scans of the spines have it.
    static let clamshell = GamePackaging(
        kind: .clamshell,
        front: Margins(top: 0.024, left: 0, bottom: 0.024, right: 0.03),
        back: Margins(top: 0.024, left: 0.03, bottom: 0.024, right: 0),
        depth: 0.138, coverAspects: sleeveAspects
    )

    /// About 135 by 125 mm, wider than high and 19 deep.
    static let dsCase = GamePackaging(
        kind: .keepCase,
        front: Margins(top: 0.025, left: 0, bottom: 0.025, right: 0.02),
        back: Margins(top: 0.025, left: 0.02, bottom: 0.025, right: 0),
        depth: 0.15, coverAspects: 0.95 ... 1.25
    )

    /// - Parameter coverAspect: width per height of the cover.
    static func of(consoleKey: String, coverAspect: CGFloat) -> GamePackaging {
        let usual: GamePackaging = switch consoleKey {
        case "arcade": .bare
        case "psx": .jewelCase(hingeText: "PlayStation")
        case "segacd", "saturn", "dreamcast", "pcenginecd": .jewelCase()
        case "ps2", "gamecube": .keepCase(.black)
        case "genesis", "sms": .clamshell
        case "wii": .keepCase(.white)
        case "wiiu": .keepCase(.blue)
        case "xbox", "xbox360": .keepCase(.green)
        case "ps3", "ps4": .blurayCase
        case "psp": .keepCase(.clear)
        case "nds": .dsCase
        default: .carton
        }
        return usual.coverAspects.contains(coverAspect) ? usual : .carton
    }

    /// The spine's width per height of the printed cover, as far as the
    /// console alone tells.
    static func spineDepth(consoleKey: String) -> CGFloat {
        let packaging = GamePackaging.of(consoleKey: consoleKey, coverAspect: 0.7)
        guard let depth = packaging.depth else { return BoxGeometry.depthRatio(spine: nil) }
        return depth * (1 + packaging.front.top + packaging.front.bottom)
    }

    /// Nil where nothing tells a back from one with the spine beside it.
    func backLayout(coverAspect: CGFloat) -> BoxBackLayout? {
        switch kind {
        case .bare, .carton: nil
        case .jewelCase: .inlay
        case .keepCase, .blurayCase, .clamshell: .sleeve(aspect: coverAspect)
        }
    }

    /// Width per height of the whole, around a cover of the aspect.
    func aspect(aroundCover aspect: CGFloat) -> CGFloat {
        (aspect + front.left + front.right) / (1 + front.top + front.bottom)
    }

    /// Where the picture goes on a side of the size.
    func pictureRect(margins: Margins, in size: CGSize) -> CGRect {
        let unit = unit(height: size.height)
        return CGRect(
            x: margins.left * unit, y: margins.top * unit,
            width: max(size.width - (margins.left + margins.right) * unit, 0),
            height: max(size.height - (margins.top + margins.bottom) * unit, 0)
        )
    }

    /// The whole around a cover that is on screen without it.
    func outerRect(aroundCover cover: CGRect) -> CGRect {
        CGRect(
            x: cover.minX - front.left * cover.height, y: cover.minY - front.top * cover.height,
            width: cover.width + (front.left + front.right) * cover.height,
            height: cover.height * (1 + front.top + front.bottom)
        )
    }

    /// The height of the printed cover in a whole of the height.
    func unit(height: CGFloat) -> CGFloat { height / (1 + front.top + front.bottom) }
}
