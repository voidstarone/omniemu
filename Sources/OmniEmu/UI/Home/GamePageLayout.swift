import Foundation

/// Where things go on a game's page. Pure, so the cover knows where it flies
/// to before the page is laid out.
struct GamePageLayout: Equatable {
    static let margin: CGFloat = 32
    static let gap: CGFloat = 36
    /// More extreme shapes are cropped, so one strip cannot fill a shelf.
    static let coverAspects: ClosedRange<CGFloat> = 0.5 ... 1.8

    let size: CGSize

    var coverColumnWidth: CGFloat { min(size.width * 0.36, 460) }
    var detailsLeading: CGFloat { Self.margin + coverColumnWidth + Self.gap }
    var backdropHeight: CGFloat { size.height * 0.68 }
    /// How far down the title starts, leaving the backdrop in view.
    var detailsTop: CGFloat { size.height * 0.34 }

    static func aspect(of imageSize: CGSize?) -> CGFloat {
        guard let imageSize, imageSize.width > 0, imageSize.height > 0 else { return PosterGeometry.placeholderAspect }
        return min(max(imageSize.width / imageSize.height, coverAspects.lowerBound), coverAspects.upperBound)
    }

    /// In the left column, from the top.
    func coverRect(aspect: CGFloat) -> CGRect {
        let room = CGSize(width: coverColumnWidth, height: max(size.height - 2 * Self.margin, 1))
        return CGRect(origin: CGPoint(x: Self.margin, y: Self.margin), size: Self.fit(aspect, in: room))
    }

    /// In the middle, as large as it goes.
    func zoomedCoverRect(aspect: CGFloat) -> CGRect {
        let fitted = Self.fit(aspect, in: CGSize(width: size.width * 0.88, height: size.height * 0.88))
        return CGRect(
            x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2, width: fitted.width, height: fitted.height
        )
    }

    private static func fit(_ aspect: CGFloat, in room: CGSize) -> CGSize {
        let width = min(room.width, room.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }
}
