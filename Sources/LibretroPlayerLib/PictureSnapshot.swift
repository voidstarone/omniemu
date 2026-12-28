import CoreGraphics
import Foundation
import ImageIO
import IOSurface
import UniformTypeIdentifiers

/// Turns the picture on the screen into a small PNG.
enum PictureSnapshot {
    static func png(of frame: VideoFrame, aspectRatio: Double, width: Int) -> Data? {
        guard frame.width > 0 else { return nil }
        return frame.pixels.withUnsafeBytes {
            png(pixels: Data($0), width: frame.width, height: frame.height, bytesPerRow: frame.width * 4,
                aspectRatio: aspectRatio, thumbnailWidth: width)
        }
    }

    static func png(of surface: IOSurfaceRef, aspectRatio: Double, width: Int) -> Data? {
        guard IOSurfaceLock(surface, .readOnly, nil) == 0 else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let bytesPerRow = IOSurfaceGetBytesPerRow(surface), height = IOSurfaceGetHeight(surface)
        let pixels = Data(bytes: IOSurfaceGetBaseAddress(surface), count: bytesPerRow * height)
        return png(pixels: pixels, width: IOSurfaceGetWidth(surface), height: height, bytesPerRow: bytesPerRow,
                   aspectRatio: aspectRatio, thumbnailWidth: width)
    }

    private static func png(
        pixels: Data, width: Int, height: Int, bytesPerRow: Int, aspectRatio: Double, thumbnailWidth: Int
    ) -> Data? {
        // The core's alpha means nothing, so it is skipped.
        let layout = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let space = CGColorSpaceCreateDeviceRGB()
        let thumbnailHeight = Int((Double(thumbnailWidth) / max(aspectRatio, 0.1)).rounded())
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                  space: space, bitmapInfo: CGBitmapInfo(rawValue: layout), provider: provider,
                  decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ),
              let context = CGContext(
                  data: nil, width: thumbnailWidth, height: thumbnailHeight, bitsPerComponent: 8, bytesPerRow: 0,
                  space: space, bitmapInfo: layout
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: thumbnailWidth, height: thumbnailHeight))
        let png = NSMutableData()
        guard let thumbnail = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, thumbnail, nil)
        return CGImageDestinationFinalize(destination) ? png as Data : nil
    }
}
