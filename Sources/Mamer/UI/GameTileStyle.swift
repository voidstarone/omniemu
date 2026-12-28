import AppKit

/// Sizes of one poster-style grid tile: an artwork box with the title
/// floating below it and an optional console/year line under that. Box
/// art varies in shape across eras and platforms, so the artwork is fitted
/// into the box at its own aspect ratio rather than cropped to one shape.
struct GameTileStyle: Equatable {
    /// Tile and artwork box width; the grid flexes it a little to fill its
    /// rows (`GridTileFit`).
    var width: CGFloat
    /// Artwork box height; art sits on the box's bottom edge so titles
    /// line up across a row whatever the art's shape. Square boxes give
    /// portrait and landscape covers the same room.
    var artHeight: CGFloat
    var titleFontSize: CGFloat
    var subtitleFontSize: CGFloat
    /// Gap between the artwork box and the title.
    var captionGap: CGFloat
    /// Gap between the title and the console/year line.
    var lineGap: CGFloat
    var cornerRadius: CGFloat

    static let desktop = GameTileStyle(
        width: 200,
        artHeight: 200,
        titleFontSize: 12,
        subtitleFontSize: 11,
        captionGap: 8,
        lineGap: 1,
        cornerRadius: 5
    )

    static let cabinet = GameTileStyle(
        width: 280,
        artHeight: 280,
        titleFontSize: 18,
        subtitleFontSize: 14,
        captionGap: 10,
        lineGap: 2,
        cornerRadius: 7
    )

    var titleFont: NSFont { .systemFont(ofSize: titleFontSize, weight: .semibold) }
    var subtitleFont: NSFont { .systemFont(ofSize: subtitleFontSize, weight: .regular) }

    /// Grid item size for the given captions: the subtitle line only
    /// takes room when one of its parts is enabled.
    func itemSize(captions: GameTileCaptions) -> CGSize {
        var height = artHeight + captionGap + Self.lineHeight(titleFont)
        if captions.showsSubtitle {
            height += lineGap + Self.lineHeight(subtitleFont)
        }
        return CGSize(width: width, height: ceil(height))
    }

    /// This style with the artwork box scaled to `width`, keeping its
    /// shape; text and gaps stay as they are.
    func resized(toWidth width: CGFloat) -> GameTileStyle {
        var style = self
        style.artHeight = (artHeight * width / self.width).rounded()
        style.width = width
        return style
    }

    static func lineHeight(_ font: NSFont) -> CGFloat {
        ceil(font.ascender - font.descender + font.leading)
    }
}

/// Where artwork lands inside its box. Pure, so the fitting rule is
/// testable without views.
enum PosterGeometry {
    /// Shape drawn while artwork loads or when a game has none: a
    /// portrait box, the most common cover shape.
    static let placeholderAspect: CGFloat = 3.0 / 4.0

    /// Share of the square on the box's shorter side every cover gets.
    /// At 0.7 every shape from 0.7:1 (DVD-style PS2 cases, Mega Drive
    /// boxes) to 1.43:1 (SNES and N64 boxes) fits a square box unclamped,
    /// so all the common cover shapes come out the same size.
    static let areaFraction: CGFloat = 0.7

    /// The rect artwork of `imageSize`'s shape is drawn in: every shape
    /// gets the same area, so portrait, square and landscape covers look
    /// equally large instead of tall covers dwarfing wide ones; shapes
    /// more extreme than the box allows are scaled down to fit. Centred
    /// horizontally, resting on the box's bottom edge (non-flipped
    /// coordinates) so titles line up. A degenerate size uses the
    /// placeholder shape.
    static func fittedRect(imageSize: CGSize?, in box: CGRect) -> CGRect {
        guard box.width > 0, box.height > 0 else { return .zero }
        let aspect: CGFloat
        if let imageSize, imageSize.width > 0, imageSize.height > 0 {
            aspect = imageSize.width / imageSize.height
        } else {
            aspect = placeholderAspect
        }
        let side = min(box.width, box.height)
        let area = areaFraction * side * side
        var size = CGSize(width: (area * aspect).squareRoot(), height: (area / aspect).squareRoot())
        let overflow = max(size.width / box.width, size.height / box.height)
        if overflow > 1 {
            size = CGSize(width: size.width / overflow, height: size.height / overflow)
        }
        let width = size.width.rounded()
        let height = size.height.rounded()
        return CGRect(
            x: (box.minX + (box.width - width) / 2).rounded(),
            y: box.minY,
            width: width,
            height: height
        )
    }
}
