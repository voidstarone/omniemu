import Foundation
import IOSurface

/// The brightness of a picture at a grid of points, to tell cheaply whether it
/// moves.
struct PictureSample: Equatable {
    static let columns = 64, rows = 48
    /// Smaller differences are noise, as from dithering.
    private static let tolerance = 8

    let points: [UInt8]

    init(points: [UInt8]) { self.points = points }

    init?(_ frame: VideoFrame) {
        guard frame.width > 0, frame.height > 0 else { return nil }
        self.init(width: frame.width, height: frame.height) { x, y in frame.pixels[y * frame.width + x] }
    }

    init?(_ surface: IOSurfaceRef) {
        guard IOSurfaceLock(surface, .readOnly, nil) == 0 else { return nil }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let start = IOSurfaceGetBaseAddress(surface), bytesPerRow = IOSurfaceGetBytesPerRow(surface)
        self.init(width: IOSurfaceGetWidth(surface), height: IOSurfaceGetHeight(surface)) { x, y in
            start.loadUnaligned(fromByteOffset: y * bytesPerRow + x * 4, as: UInt32.self)
        }
    }

    private init(width: Int, height: Int, pixel: (Int, Int) -> UInt32) {
        var points: [UInt8] = []
        points.reserveCapacity(Self.columns * Self.rows)
        for row in 0 ..< Self.rows {
            for column in 0 ..< Self.columns {
                let color = pixel(column * width / Self.columns, row * height / Self.rows)
                points.append(UInt8(((color >> 16 & 0xFF) + (color >> 8 & 0xFF) * 2 + (color & 0xFF)) / 4))
            }
        }
        self.points = points
    }

    /// The share of the picture that differs, from 0 to 1.
    func difference(from other: PictureSample) -> Double {
        guard points.count == other.points.count, !points.isEmpty else { return 1 }
        let changed = zip(points, other.points).count { abs(Int($0) - Int($1)) > Self.tolerance }
        return Double(changed) / Double(points.count)
    }
}
