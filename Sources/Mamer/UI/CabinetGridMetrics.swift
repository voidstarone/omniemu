import CoreGraphics

/// Layout constants of the cabinet game grid, and the column arithmetic
/// derived from them. One source for the values the collection view is
/// installed with and the d-pad navigation steps by.
struct CabinetGridMetrics: Equatable {
    var itemSize: CGSize
    /// Minimum horizontal gap between items.
    var interitemSpacing: CGFloat
    /// Gap between rows.
    var lineSpacing: CGFloat
    var leftInset: CGFloat
    var rightInset: CGFloat
    var topInset: CGFloat
    var bottomInset: CGFloat

    /// The grid the cabinet installs.
    static let cabinet = CabinetGridMetrics(
        itemSize: CGSize(width: 330, height: 286),
        interitemSpacing: 14,
        lineSpacing: 14,
        leftInset: 20,
        rightInset: 20,
        topInset: 12,
        bottomInset: 20
    )

    /// How many items a flow layout fits per row in a view `width` wide:
    /// n items need `n * itemWidth + (n - 1) * spacing` inside the width
    /// left after the section insets. Always at least 1.
    func columnCount(forWidth width: CGFloat) -> Int {
        let available = width - leftInset - rightInset
        let stride = itemSize.width + interitemSpacing
        guard stride > 0 else { return 1 }
        return max(1, Int(((available + interitemSpacing) / stride).rounded(.down)))
    }
}
