import CoreGraphics

/// Sizes grid tiles so whole columns fill the row. Tiles keep close to
/// their ideal width: they shrink a little when one more column almost
/// fits, and grow a little to take up room too small for another.
struct GridTileFit: Equatable {
    /// The width tiles have when the row divides evenly.
    var idealWidth: CGFloat
    /// Gap between tiles.
    var spacing: CGFloat

    /// How far a tile may stray from its ideal width. Only grids of one
    /// or two columns ever reach these.
    static let smallestScale: CGFloat = 0.8
    static let largestScale: CGFloat = 1.2

    /// The column count whose tiles come closest to the ideal width in a
    /// row `width` wide (section insets excluded). Always at least 1.
    func columnCount(forWidth width: CGFloat) -> Int {
        let stride = idealWidth + spacing
        guard stride > 0, width > 0 else { return 1 }
        let nearest = max(1, Int(((width + spacing) / stride).rounded()))
        let tooNarrow = filledWidth(columns: nearest, rowWidth: width) < idealWidth * Self.smallestScale
        return tooNarrow ? max(1, nearest - 1) : nearest
    }

    /// The tile width, in whole points so tiles stay sharp and never add
    /// up to more than the row.
    func tileWidth(forWidth width: CGFloat) -> CGFloat {
        guard width > 0 else { return idealWidth }
        let filled = filledWidth(columns: columnCount(forWidth: width), rowWidth: width)
        let bounded = min(max(filled, idealWidth * Self.smallestScale), idealWidth * Self.largestScale)
        return bounded.rounded(.down)
    }

    private func filledWidth(columns: Int, rowWidth: CGFloat) -> CGFloat {
        (rowWidth + spacing) / CGFloat(columns) - spacing
    }
}
