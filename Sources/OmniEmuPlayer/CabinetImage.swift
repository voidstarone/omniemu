import CoreGraphics
import Foundation
import ImageIO
import LibretroPlayerLib

/// A cabinet to draw around the game.
struct CabinetPicture {
    let framing: any CabinetFraming
    let image: CGImage
    /// Of a coin slot, when `image` has none.
    let slot: CGImage?
}

/// What is printed on a cabinet for the game played in it.
struct CabinetPrints {
    let title: CGImage?
    /// Above the coin slots.
    let heading: CGImage?
}

/// Reads the pictures of cabinets that come with the player.
protocol CabinetImageLoading {
    func image(named name: String) -> CGImage?
}

struct CabinetImageLoaderImpl: CabinetImageLoading {
    let bundle: Bundle

    func image(named name: String) -> CGImage? {
        bundle.url(forResource: name, withExtension: "heic")
            .flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }
}
