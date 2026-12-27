import Foundation

/// What a GameCube or Wii image says about itself.
struct NintendoDisc: Equatable, Sendable {
    enum Platform: Equatable, Sendable {
        case gameCube
        case wii
    }

    let platform: Platform
    /// The id Nintendo gave the game: "GM4P01" on discs, "WALE" for
    /// downloaded titles. Nil when it cannot be read.
    let gameID: String?
    /// The disc header's own name for the game.
    let title: String?
    /// What Dolphin calls the settings file for exactly this release: the
    /// id and revision, "GM4P01r0". Nil when the id cannot be read.
    var settingsName: String?
}

/// Identifies GameCube and Wii images. Not tied to an actor: reads block
/// on disk I/O and run off the main actor.
protocol NintendoDiscReading: Sendable {
    /// Nil when the file cannot be read or is no GameCube or Wii image.
    func disc(at url: URL) -> NintendoDisc?
}

struct NintendoDiscReaderImpl: NintendoDiscReading {
    func disc(at url: URL) -> NintendoDisc? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return NintendoDiscImage.disc { offset, count in
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: count) else { return nil }
            return [UInt8](data)
        }
    }
}

/// The image formats Dolphin starts, told apart by their first bytes and
/// never by extension (.iso is every console's). All but GCZ keep the disc
/// header readable at a fixed place, so identifying one takes a read or
/// two of a few bytes, whatever the image's size.
enum NintendoDiscImage {
    /// Reads `count` bytes at `offset`; fewer back means the file ended.
    typealias Read = (_ offset: UInt64, _ count: Int) -> [UInt8]?

    /// Enough for every container's own fields and a plain disc's header.
    private static let headLength = 0x80

    static func disc(read: Read) -> NintendoDisc? {
        guard let head = read(0, headLength), head.count == headLength else { return nil }
        switch Array(head.prefix(4)) {
        case Array("RVZ\u{1}".utf8), Array("WIA\u{1}".utf8):
            // A 0x48-byte file header, 0x10 bytes of fields, then the
            // disc's first 0x80 bytes, never compressed.
            return disc(headerAt: 0x58, read: read)
        case Array("CISO".utf8):
            // Block size, then a map of the blocks present, up to 0x8000.
            return head[8] != 0 ? disc(headerAt: 0x8000, read: read) : nil
        case Array("WBFS".utf8):
            // The first disc's header fills the second drive sector.
            let sectorShift = head[8]
            guard (9 ... 16).contains(sectorShift), head[12] != 0 else { return nil }
            return disc(headerAt: 1 << UInt64(sectorShift), read: read)
        case [0x01, 0xC0, 0x0B, 0xB1]:
            return gczDisc(head, read: read)
        case [0x00, 0x00, 0x00, 0x20]:
            return wadTitle(head, read: read)
        default:
            return DiscHeader.parse(head)
        }
    }

    private static func disc(headerAt offset: UInt64, read: Read) -> NintendoDisc? {
        read(offset, DiscHeader.length).flatMap(DiscHeader.parse)
    }

    /// GCZ compresses the disc header too, as part of the first block; its
    /// own header says which console.
    private static func gczDisc(_ head: [UInt8], read: Read) -> NintendoDisc? {
        if let disc = gczFirstBlock(head, read: read).flatMap(DiscHeader.parse) { return disc }
        switch head[4] {
        case 0: return NintendoDisc(platform: .gameCube, gameID: nil, title: nil)
        case 1: return NintendoDisc(platform: .wii, gameID: nil, title: nil)
        default: return nil
        }
    }

    /// Dolphin's DiscIO/CompressedBlob: a 32-byte header with the block size
    /// and count, a position and a checksum per block, then the blocks,
    /// each a zlib stream unless the top bit of its position is set.
    private static func gczFirstBlock(_ head: [UInt8], read: Read) -> [UInt8]? {
        let blockSize = Int(le32(head, 24)), blockCount = UInt64(le32(head, 28))
        guard (DiscHeader.length ... 1 << 24).contains(blockSize), blockCount > 1 else { return nil }
        let isStored = head[39] & 0x80 != 0
        let start = UInt64(le32(head, 32)), end = UInt64(le32(head, 40))
        let zlibHeader = 2, zlibChecksum = 4
        guard end > start, end - start <= blockSize,
              let block = read(32 + blockCount * 12 + start, Int(end - start)), block.count > zlibHeader + zlibChecksum
        else { return nil }
        if isStored { return block }
        let deflated = Data(block[zlibHeader ..< block.count - zlibChecksum])
        return (try? (deflated as NSData).decompressed(using: .zlib)).map { [UInt8]($0 as Data) }
    }

    /// An installable Wii title (WiiWare, Virtual Console). Only channels
    /// are games; the rest are system software and add-on data. The title
    /// id sits in the title metadata, after the header, certificates and
    /// ticket, each padded to 0x40 bytes.
    private static func wadTitle(_ head: [UInt8], read: Read) -> NintendoDisc? {
        guard head[4] == 0x49, head[5] == 0x73 else { return nil } // "Is"
        func padded(_ offset: Int) -> UInt64 {
            (UInt64(be32(head, offset)) + 0x3F) & ~0x3F
        }
        let metadata = padded(0x00) + padded(0x08) + padded(0x10)
        let titleIDOffset: UInt64 = 0x18C
        let channel: UInt32 = 0x0001_0001
        guard let id = read(metadata + titleIDOffset, 8), id.count == 8, be32(id, 0) == channel,
              let gameID = gameID(id[4...]) else { return nil }
        return NintendoDisc(
            platform: .wii, gameID: gameID, title: nil,
            settingsName: wadSettingsName(titleID: id, metadata: metadata, read: read)
        )
    }

    /// Dolphin adds the maker's code to a title's id, or spells the whole
    /// title id in hex when that gives no proper id (TMDReader::GetGameID).
    private static func wadSettingsName(titleID: [UInt8], metadata: UInt64, read: Read) -> String? {
        let makerOffset: UInt64 = 0x198, versionOffset: UInt64 = 0x1DC
        guard let maker = read(metadata + makerOffset, 2), maker.count == 2,
              let version = read(metadata + versionOffset, 2), version.count == 2 else { return nil }
        let id = gameID((titleID[4...] + maker)[...]) ?? titleID.map { String(format: "%02x", $0) }.joined()
        return "\(id)r\(Int(version[0]) << 8 | Int(version[1]))"
    }

    /// The start of every GameCube and Wii disc: the game id, a magic
    /// number per console, and the title at 0x20.
    private enum DiscHeader {
        static let length = 0x60
        private static let wiiMagic: UInt32 = 0x5D1C_9EA3
        private static let gameCubeMagic: UInt32 = 0xC233_9F3D

        static func parse(_ bytes: [UInt8]) -> NintendoDisc? {
            guard bytes.count >= length else { return nil }
            let platform: NintendoDisc.Platform
            if be32(bytes, 0x18) == wiiMagic {
                platform = .wii
            } else if be32(bytes, 0x1C) == gameCubeMagic {
                platform = .gameCube
            } else {
                return nil
            }
            // Japanese discs may spell it in Shift JIS: no title then.
            let title = String(bytes: bytes[0x20 ..< length].prefix { $0 != 0 }, encoding: .utf8)?
                .trimmingCharacters(in: .whitespaces)
            let id = gameID(bytes[0 ..< 6])
            return NintendoDisc(
                platform: platform,
                gameID: id,
                title: title.flatMap { $0.isEmpty ? nil : $0 },
                settingsName: id.map { "\($0)r\(bytes[7])" }
            )
        }
    }

    private static func gameID(_ bytes: ArraySlice<UInt8>) -> String? {
        let id = String(decoding: bytes, as: UTF8.self)
        return id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? id : nil
    }

    private static func le32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0 ..< 4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32(bytes[offset + $1]) }
    }

    private static func be32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0 ..< 4).reduce(UInt32(0)) { $0 << 8 | UInt32(bytes[offset + $1]) }
    }
}
