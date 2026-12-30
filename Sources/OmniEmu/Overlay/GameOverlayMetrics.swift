import CoreGraphics

/// The overlay's sizes, which shrink with the window it covers. Each kind of
/// text shrinks no further than it can be read, and what holds it goes along.
struct GameOverlayMetrics: Equatable, Sendable {
    /// 1 on a display.
    let scale: CGFloat
    let showsArtwork: Bool

    /// From the largest down.
    static let scales: [CGFloat] = stride(from: 100, through: 45, by: -5).map { CGFloat($0) / 100 }
    /// The artwork goes where the text would otherwise be smaller than this
    /// and gain from the room.
    static let smallestScaleBesideArtwork: CGFloat = 0.8

    var titleFont: CGFloat { max(40 * scale, 18) }
    var titleWidth: CGFloat { 560 * titleFont / 40 }
    var subtitleFont: CGFloat { max(17 * scale, 11) }
    var clockFont: CGFloat { max(28 * scale, 15) }

    var buttonFont: CGFloat { max(19 * scale, 12) }
    var buttonSize: CGSize { CGSize(width: 340 * buttonFont / 19, height: 52 * buttonFont / 19) }
    var buttonInset: CGFloat { 20 * buttonFont / 19 }
    var buttonCorner: CGFloat { 10 * buttonFont / 19 }

    var detailFont: CGFloat { max(15 * scale, 11) }
    /// Room for the longest text, so the menu does not move under it.
    var detailSize: CGSize { CGSize(width: 480 * detailFont / 15, height: 60 * detailFont / 15) }
    var hintsFont: CGFloat { max(14 * scale, 11) }

    var artworkSize: CGSize { CGSize(width: 240 * scale, height: 320 * scale) }
    var artworkGap: CGFloat { 40 * scale }
    var spacing: CGFloat { 8 * scale }
    var gapAboveMenu: CGFloat { 28 * scale }
    var gapBelowMenu: CGFloat { 16 * scale }

    /// The clock and the hints keep these from the edges, which are closer
    /// in a window than on a display.
    var topMargin: CGFloat { inWindow(48) }
    var sideMargin: CGFloat { inWindow(56) }

    private func inWindow(_ margin: CGFloat) -> CGFloat { max(margin * (2 * scale - 1), 12) }
}
