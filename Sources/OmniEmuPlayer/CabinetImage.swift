import CoreGraphics
import Foundation
import ImageIO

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
