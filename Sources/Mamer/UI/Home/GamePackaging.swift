import CoreGraphics

/// What a game was sold in, measured off the real thing. Pure. Lengths are
/// fractions of the height of the printed cover, unless they say otherwise.
struct GamePackaging: Equatable {
    enum Kind: Equatable {
        /// Only the picture.
        case bare
        /// Printed card.
        case carton
        /// A CD case: the booklet beside a dark hinge, under clear plastic.
        case jewelCase
        /// A DVD case: a sleeve around a moulded shell.
        case keepCase
    }

    enum Plastic: Equatable {
        case black, white, clear
    }

    /// What shows of the packaging around a picture.
    struct Margins: Equatable {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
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

    /// Degrees a box is turned by to show its spine.
    static let restingYaw: Double = 28

    static let bare = GamePackaging(kind: .bare)
    static let carton = GamePackaging(kind: .carton)

    /// 142 by 125 mm, 10 deep, around a booklet of 120 by 120.
    static func jewelCase(hingeText: String? = nil) -> GamePackaging {
        GamePackaging(
            kind: .jewelCase,
            front: Margins(top: 0.021, left: 0.135, bottom: 0.021, right: 0.028),
            back: Margins(top: 0.021, left: 0.028, bottom: 0.021, right: 0.028),
            depth: 0.08, hingeText: hingeText
        )
    }

    /// 135 by 190 mm, around a sleeve of 183.
    static func keepCase(_ plastic: Plastic, depth: CGFloat? = 0.079) -> GamePackaging {
        GamePackaging(
            kind: .keepCase, plastic: plastic,
            front: Margins(top: 0.019, left: 0.008, bottom: 0.019, right: 0.022),
            back: Margins(top: 0.019, left: 0.022, bottom: 0.019, right: 0.008),
            depth: depth
        )
    }

    /// - Parameter coverAspect: width per height of the cover. One of another
    ///   shape is not from such a case: a longbox, or a screenshot standing in.
    static func of(consoleKey: String, coverAspect: CGFloat) -> GamePackaging {
        let usual: GamePackaging = switch consoleKey {
        case "arcade": .bare
        case "psx": .jewelCase(hingeText: "PlayStation")
        case "segacd", "saturn", "dreamcast", "pcenginecd": .jewelCase()
        case "ps2", "gamecube": .keepCase(.black)
        case "genesis", "sms": .keepCase(.black, depth: nil)
        case "wii": .keepCase(.white)
        case "ps3", "psp": .keepCase(.clear)
        default: .carton
        }
        return switch usual.kind {
        case .jewelCase where !(0.88 ... 1.12).contains(coverAspect): .carton
        case .keepCase where !(0.55 ... 0.82).contains(coverAspect): .carton
        default: usual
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
