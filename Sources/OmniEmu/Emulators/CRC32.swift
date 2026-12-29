import Foundation
import zlib

/// The CRC-32 zip archives and No-Intro style dats key files by, from the
/// system zlib.
enum CRC32 {
    static func checksum(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { buffer in
            var crc: uLong = 0
            var rest = UnsafeRawBufferPointer(buffer)
            // zlib takes a 32-bit length; feed larger buffers in chunks.
            while !rest.isEmpty {
                let chunk = min(rest.count, Int(UInt32.max))
                crc = zlib.crc32(crc, rest.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt(chunk))
                rest = UnsafeRawBufferPointer(rebasing: rest[chunk...])
            }
            return UInt32(crc)
        }
    }
}
