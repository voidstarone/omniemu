import Foundation

/// What a PS3 .pkg header says about its content: the content ID (e.g.
/// "EP9000-BCES00001_00-RFOMMAPPACK00001"), the title it belongs to and
/// whether it is a whole game, an update or add-on data.
struct PS3PackageInfo: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A game installed to the hard disk (PARAM.SFO category "HG").
        case game
        /// A patch for an installed or disc game.
        case update
        /// Add-on game data (DLC), installed beside its game.
        case additionalContent
        /// Themes, avatars, PSP or classics content and anything else.
        case other
    }

    /// Content ID from the header, 36 ASCII characters.
    let contentID: String
    /// Metadata content type (0x04 game data, 0x05 game executable, ...),
    /// nil when the header carries none.
    let contentType: UInt32?
    /// Metadata package flags; 0x10 marks a cumulative patch.
    let packageFlags: UInt32?

    /// The title ID inside the content ID ("BCES00001"), the folder
    /// RPCS3 installs into under dev_hdd0/game.
    var titleID: String? {
        // Content ID layout: 6-char service ID, '-', 9-char title ID, '_'.
        let characters = Array(contentID)
        guard characters.count >= 16, characters[6] == "-" else { return nil }
        let id = String(characters[7 ..< 16])
        return id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? id : nil
    }

    var kind: Kind {
        switch contentType {
        case PS3PackageReader.ContentType.gameExecutable:
            return .game
        case PS3PackageReader.ContentType.gameData:
            let isPatch = (packageFlags ?? 0) & PS3PackageReader.PackageFlag.cumulativePatch != 0
            return isPatch ? .update : .additionalContent
        default:
            return .other
        }
    }
}

/// Reads the header of a PS3 .pkg file. Everything RPCS3 needs to know
/// before installing sits in the first few hundred bytes, all big-endian:
/// magic 0x7F 'P' 'K' 'G' at 0, metadata offset at 0x08, metadata count
/// at 0x0C, the content ID at 0x30, then (id, size, value) metadata
/// records. Files without the magic (e.g. game data archives that merely
/// end in .pkg) are rejected.
enum PS3PackageReader {
    /// Bytes read from the start of a file; covers the header and the
    /// metadata records of every retail package.
    static let headerLength = 4096

    enum ContentType {
        static let gameData: UInt32 = 0x04
        static let gameExecutable: UInt32 = 0x05
    }

    enum PackageFlag {
        static let cumulativePatch: UInt32 = 0x10
    }

    private enum MetadataID {
        static let contentType: UInt32 = 0x02
        static let packageFlags: UInt32 = 0x03
    }

    private static let magic: [UInt8] = [0x7F, 0x50, 0x4B, 0x47]
    private static let contentIDOffset = 0x30
    private static let contentIDLength = 0x24

    /// Reads the header of the file at `url`; nil when it cannot be read
    /// or is not a PS3 package.
    static func read(contentsOf url: URL) -> PS3PackageInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: headerLength) else { return nil }
        return read(data)
    }

    /// Parses header bytes (the start of a file).
    static func read(_ data: Data) -> PS3PackageInfo? {
        let bytes = [UInt8](data.prefix(headerLength))
        guard bytes.count >= contentIDOffset + contentIDLength, Array(bytes[0 ..< 4]) == magic else { return nil }

        let idBytes = bytes[contentIDOffset ..< contentIDOffset + contentIDLength].prefix { $0 != 0 }
        guard !idBytes.isEmpty, idBytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return nil }
        let contentID = String(decoding: idBytes, as: UTF8.self)

        var contentType: UInt32?
        var packageFlags: UInt32?
        var offset = Int(be32(bytes, at: 0x08))
        let count = Int(be32(bytes, at: 0x0C))
        for _ in 0 ..< min(count, 64) {
            guard offset + 8 <= bytes.count else { break }
            let id = be32(bytes, at: offset)
            let size = Int(be32(bytes, at: offset + 4))
            let value = offset + 8
            if size == 4, value + 4 <= bytes.count {
                switch id {
                case MetadataID.contentType: contentType = be32(bytes, at: value)
                case MetadataID.packageFlags: packageFlags = be32(bytes, at: value)
                default: break
                }
            }
            offset = value + size
        }
        return PS3PackageInfo(contentID: contentID, contentType: contentType, packageFlags: packageFlags)
    }

    private static func be32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset]) << 24
            | UInt32(bytes[offset + 1]) << 16
            | UInt32(bytes[offset + 2]) << 8
            | UInt32(bytes[offset + 3])
    }
}
