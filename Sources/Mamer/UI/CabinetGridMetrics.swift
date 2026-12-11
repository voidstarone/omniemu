import CoreGraphics

/// Layout constants of the cabinet game grid, and the column arithmetic
/// derived from them. One source for the values the collection view is
/// installed with and the d-pad navigation steps by.
struct CabinetGridMetrics: Equatable {
    /// Item width; heights come from `GameTileStyle` and the caption
    /// settings, which do not affect columns.
    var itemWidth: CGFloat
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
        itemWidth: GameTileStyle.cabinet.width,
        interitemSpacing: 20,
        lineSpacing: 20,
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
        let stride = itemWidth + interitemSpacing
        guard stride > 0 else { return 1 }
        return max(1, Int(((available + interitemSpacing) / stride).rounded(.down)))
    }
}

/// Where one d-pad step lands in a row-major grid. Pure, so the stepping
/// rules are unit-testable without a collection view.
enum GridNavigation {
    /// The index one step from `current` in a grid of `count` items laid
    /// out `columns` per row, or nil when the step would leave the grid.
    /// `dy` is +1 for up (gamepad convention); a vertical step wins over a
    /// horizontal one. With nothing selected, a step right or down starts
    /// at the first item and a step left or up at the last.
    static func nextIndex(from current: Int?, dx: Int, dy: Int, columns: Int, count: Int) -> Int? {
        guard count > 0, dx != 0 || dy != 0 else { return nil }
        guard let current else {
            let forward = dy != 0 ? dy < 0 : dx > 0
            return forward ? 0 : count - 1
        }
        let next = dy != 0 ? current - dy.signum() * max(columns, 1) : current + dx.signum()
        return (0..<count).contains(next) ? next : nil
    }
}
