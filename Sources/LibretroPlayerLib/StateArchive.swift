import Foundation

/// How save states are kept on disk: compressed, because some cores hand
/// out a buffer of a hundred megabytes that is mostly empty.
enum StateArchive {
    private static let marker = Data("MAMERST1".utf8)

    static func pack(_ state: Data) throws -> Data {
        // LZ4 keeps up with the game; stronger methods would make it stutter.
        try marker + (state as NSData).compressed(using: .lz4)
    }

    /// States written before they were compressed come back as they are.
    static func unpack(_ file: Data) throws -> Data {
        guard file.starts(with: marker) else { return file }
        return try (Data(file.dropFirst(marker.count)) as NSData).decompressed(using: .lz4) as Data
    }
}
