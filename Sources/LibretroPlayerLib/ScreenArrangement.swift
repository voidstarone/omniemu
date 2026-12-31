import CoreGraphics
import PlayerControl

/// Where the parts of a core's picture go in the one the player shows.
public struct ScreenArrangement: Equatable, Sendable {
    /// Rectangles are fractions of the core's or the shown picture, from the
    /// upper left corner.
    public struct Piece: Equatable, Sendable {
        public var source: CGRect
        public var place: CGRect
        /// A finger is felt there.
        public var isTouchScreen: Bool

        /// The same within a view that shows the whole picture at `picture`.
        public func placement(in picture: PicturePlacement) -> PicturePlacement {
            let middle = SIMD2(Double(place.midX), Double(place.midY)) * 2 - 1
            return PicturePlacement(
                center: picture.center + middle * picture.extent,
                extent: SIMD2(Double(place.width), Double(place.height)) * picture.extent
            )
        }
    }

    public var pieces: [Piece]
    /// The shown picture's aspect ratio, per that of the core's.
    public var shape: Double

    private static let all = CGRect(x: 0, y: 0, width: 1, height: 1)
    private static let upper = CGRect(x: 0, y: 0, width: 1, height: 0.5)
    private static let lower = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)

    /// The picture as the core draws it.
    public static let whole = ScreenArrangement(pieces: [Piece(source: all, place: all, isTouchScreen: true)], shape: 1)
    /// Of two screens above each other, of which the lower one feels touches.
    static let stacked = ScreenArrangement(
        pieces: [Piece(source: upper, place: upper, isTouchScreen: false), Piece(source: lower, place: lower, isTouchScreen: true)],
        shape: 1
    )
    static let sideBySide = ScreenArrangement(
        pieces: [
            Piece(source: upper, place: CGRect(x: 0, y: 0, width: 0.5, height: 1), isTouchScreen: false),
            Piece(source: lower, place: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), isTouchScreen: true),
        ],
        shape: 4
    )
    static let upperOnly = ScreenArrangement(pieces: [Piece(source: upper, place: all, isTouchScreen: false)], shape: 2)
    static let lowerOnly = ScreenArrangement(pieces: [Piece(source: lower, place: all, isTouchScreen: true)], shape: 2)
}

public extension ScreenControl {
    /// What the game's own place shows: the window or, if it is streamed, the TV.
    func arrangement(for screens: ConsoleScreens) -> ScreenArrangement {
        switch self {
        case .cemu: .whole
        case .doubleScreen:
            switch screens {
            case .sideBySide: .sideBySide
            case .top, .apart: .upperOnly
            case .touch: .lowerOnly
            case .stacked, .tv, .gamePad, .both: .stacked
            }
        }
    }

    /// What OmniEmu's window shows of a game on the TV; nil for nothing.
    func windowArrangement(for screens: ConsoleScreens) -> ScreenArrangement? { screens == .apart ? .lowerOnly : nil }
}
