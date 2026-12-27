import CLibretro
import Foundation

/// The pixel layouts a software-rendered core may draw in.
public enum CorePixelFormat: Sendable {
    /// libretro's default, for cores that never choose.
    case xrgb1555
    case xrgb8888
    case rgb565

    init?(_ format: retro_pixel_format) {
        switch format {
        case RETRO_PIXEL_FORMAT_0RGB1555: self = .xrgb1555
        case RETRO_PIXEL_FORMAT_XRGB8888: self = .xrgb8888
        case RETRO_PIXEL_FORMAT_RGB565: self = .rgb565
        default: return nil
        }
    }

    var bytesPerPixel: Int { self == .xrgb8888 ? 4 : 2 }

    /// An opaque pixel as 0xAARRGGBB, which is BGRA in memory. Narrow
    /// channels repeat their top bits so full white stays full white.
    func opaque(_ pixel: UInt16) -> UInt32 {
        let value = UInt32(pixel)
        let red, green: UInt32
        if self == .rgb565 {
            red = value >> 11 & 0x1F
            let six = value >> 5 & 0x3F
            green = six << 2 | six >> 4
        } else {
            red = value >> 10 & 0x1F
            let five = value >> 5 & 0x1F
            green = five << 3 | five >> 2
        }
        let blue = value & 0x1F
        return 0xFF00_0000 | (red << 3 | red >> 2) << 16 | green << 8 | (blue << 3 | blue >> 2)
    }
}

/// The picture a core drew last, as tightly packed BGRA.
public struct VideoFrame: Sendable {
    public private(set) var width = 0
    public private(set) var height = 0
    public private(set) var pixels: [UInt32] = []

    public init() {}

    /// Copies a core's picture in. `pitch` is its bytes per row, which can
    /// include padding.
    mutating func update(
        from data: UnsafeRawPointer,
        width: Int,
        height: Int,
        pitch: Int,
        format: CorePixelFormat
    ) {
        guard width > 0, height > 0, pitch >= width * format.bytesPerPixel else { return }
        self.width = width
        self.height = height
        if pixels.count != width * height {
            pixels = [UInt32](repeating: 0, count: width * height)
        }
        pixels.withUnsafeMutableBufferPointer { output in
            for y in 0 ..< height {
                let row = data + y * pitch
                let base = y * width
                if format == .xrgb8888 {
                    for x in 0 ..< width {
                        output[base + x] = row.loadUnaligned(fromByteOffset: x * 4, as: UInt32.self) | 0xFF00_0000
                    }
                } else {
                    for x in 0 ..< width {
                        output[base + x] = format.opaque(row.loadUnaligned(fromByteOffset: x * 2, as: UInt16.self))
                    }
                }
            }
        }
    }
}
