import CoreGraphics

/// Where a picture of a cabinet goes, with the origin at the view's top left.
public struct CabinetArtPlacement: Equatable, Sendable {
    /// All of it that is shown, some perhaps outside the view.
    public let frame: CGRect
    public var cut = CabinetCut.none
}

/// What is left out of a cabinet's picture at each side of its middle, so
/// that one picture serves screens of every width. Lengths are parts of the
/// uncut picture's width.
public struct CabinetCut: Equatable, Sendable {
    public let width: Double
    /// How far from the middle the cut begins, and over how much the parts
    /// beside it blend.
    public let start: Double
    public let blend: Double

    public static let none = CabinetCut(width: 0, start: 1, blend: 1)
}

/// Where a player's coin slot goes.
public struct CoinSlotPlacement: Equatable, Sendable {
    /// Its lit part.
    public let lens: PicturePlacement
    /// Where shots count as at the slot.
    public let target: PicturePlacement
    /// Where its own picture goes; nil when the cabinet's picture has it.
    public var picture: PicturePlacement?
}

/// Decides where a cabinet and what is on it go, with the game on its screen.
public protocol CabinetFraming: PictureFraming {
    var art: any CabinetArt { get }
    func artPlacement(aspectRatio: Double, in view: CGSize) -> CabinetArtPlacement
    /// The slots of those who play here, by player.
    func coinSlots(aspectRatio: Double, in view: CGSize) -> [CoinSlotPlacement]
    /// Where the words above the slots go, part of them perhaps outside the
    /// view; nil without slots.
    func coinHeading(aspectRatio: Double, in view: CGSize) -> PicturePlacement?
    /// Where the words on the marquee go, whose print is `shape` times as wide
    /// as high, part of them perhaps outside the view.
    func marquee(shape: Double, aspectRatio: Double, in view: CGSize) -> PicturePlacement
    /// The files with the parts that move, for those who play here.
    var partPictures: [String] { get }
    /// Where those parts go, in the order to draw them in.
    func parts(controls: CabinetControls, in view: CGSize) -> [CabinetPartPlacement]
}

/// A picture of a cabinet, and what is where on it.
public protocol CabinetArt: Sendable {
    /// What OmniEmu calls it, and the name of its file.
    var name: String { get }
    /// Nil on a cabinet that is not shot at.
    var coinPanel: CoinPanel? { get }
    /// The name of the file with a coin slot, when the cabinet's picture has
    /// none.
    var slotPicture: String? { get }
    /// Whether it is driven, so that real wheels go to the first players.
    var hasWheel: Bool { get }
    /// Nil when the cabinet has no place for a player there.
    /// - Parameter coinSlots: how many the game has use for, on a cabinet
    ///   without slots of its own.
    func framing(for seat: PlayerSeat, coinSlots: Int) -> (any CabinetFraming)?
}

/// The place on a cabinet's marquee for words, in the units of the script that
/// renders it.
struct MarqueePlace: Sendable {
    /// What a marquee says when the user chose nothing else.
    static let usualText = "OMNIEMU"

    /// How far its middle is below that of the picture.
    let drop: Double
    let height: Double
    /// As wide as the words may be. Longer ones are made smaller.
    let width: Double

    /// Around the marquee's middle, for a print `shape` times as wide as high.
    func size(shape: Double, within limit: Double = .infinity) -> CGSize {
        let width = min(height * shape, width, limit)
        return CGSize(width: width, height: width / shape)
    }
}

/// Every cabinet there is a picture of.
public enum CabinetArts {
    public static let all: [any CabinetArt] = TwinCabinetArt.all + SoloCabinetArt.all

    static func art(named name: String) -> (any CabinetArt)? { all.first { $0.name == name } }
}

/// The coin slots of a cabinet, in the units of the script
/// that renders it. Heights are from the middle of the picture downwards.
public struct CoinPanel: Equatable, Sendable {
    /// The slots, from the left: how far right of the picture's middle each
    /// is, and how far below it all are.
    let offsets: [Double]
    let drop: Double
    /// The lit part of a slot, which is to the right of its middle.
    public let lens: CGSize
    let lensShift: Double
    /// How far around its middle a shot counts. That is well beside it: no
    /// gun is exact, and nothing on the cabinet shows where it aims.
    let reach: CGSize
    /// The words above the slots, across the middle.
    public let heading: CGRect

    var lenses: [CGRect] {
        offsets.map {
            CGRect(x: $0 + lensShift - lens.width / 2, y: drop - lens.height / 2, width: lens.width, height: lens.height)
        }
    }

    /// Where shots count as at each slot.
    var targets: [CGRect] {
        offsets.map {
            CGRect(x: $0 - reach.width, y: drop - reach.height, width: reach.width * 2, height: reach.height * 2)
        }
    }

    func with(offsets: [Double]) -> CoinPanel {
        CoinPanel(offsets: offsets, drop: drop, lens: lens, lensShift: lensShift, reach: reach, heading: heading)
    }
}
