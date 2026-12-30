import Foundation

/// The two consoles whose discs share one file system.
enum XboxGeneration: Equatable, Sendable {
    case xbox
    case xbox360
}

/// Tells an Xbox disc image by the program on it.
protocol XboxDiscReading: Sendable {
    /// Nil for what is not such a disc. Blocks on disk I/O.
    func generation(ofDisc url: URL) -> XboxGeneration?
}

/// A game downloaded to an Xbox 360, in the one file the console keeps it in.
/// Its name is a row of digits without a file type.
struct XboxPackage: Equatable, Sendable {
    /// Whether the file is something to start: most are not, but add-ons,
    /// updates, saves and pictures.
    let isGame: Bool
    /// As the console's menu shows it.
    let title: String?
}

protocol XboxPackageReading: Sendable {
    /// Nil for what is not a package. Blocks on disk I/O.
    func package(at url: URL) -> XboxPackage?
}

struct XboxGameReaderImpl: XboxDiscReading, XboxPackageReading {
    let files: FilePartReading

    // MARK: - Discs

    private static let sectorSize: UInt64 = 2048
    private static let magic = Data("MICROSOFT*XBOX*MEDIA".utf8)
    private static let magicSector: UInt64 = 32
    /// Where the games' part of a disc starts: at once in an image with
    /// nothing else in it, else after the film that other players show.
    private static let partitions: [UInt64] = [0, 0x1830_0000, 0xFD9_0000, 0x208_0000, 0xFB20, 0x2_0600]
    /// Even discs with many files at the top need only a few kilobytes.
    private static let maxDirectorySize = 256 * 1024
    private static let programs: [(name: String, generation: XboxGeneration)] = [
        ("default.xex", .xbox360), ("default.xbe", .xbox),
    ]

    func generation(ofDisc url: URL) -> XboxGeneration? {
        for partition in Self.partitions {
            // The magic, the first directory's sector and its size.
            guard let head = part(of: url, at: partition + Self.magicSector * Self.sectorSize, count: 28),
                  head.starts(with: Self.magic) else { continue }
            let sector = Self.littleEndian(head, at: 20), size = Int(Self.littleEndian(head, at: 24))
            guard size > 0, let directory = part(
                of: url, at: partition + UInt64(sector) * Self.sectorSize, count: min(size, Self.maxDirectorySize)
            ) else { return nil }
            return Self.programs.first { Self.lists($0.name, in: directory) }?.generation
        }
        return nil
    }

    /// Every entry has its name's length right before the name.
    private static func lists(_ name: String, in directory: Data) -> Bool {
        let lowercased = Data(directory.map { (0x41 ... 0x5A).contains($0) ? $0 + 0x20 : $0 })
        return lowercased.range(of: Data([UInt8(name.utf8.count)]) + Data(name.utf8)) != nil
    }

    private static func littleEndian(_ data: Data, at offset: Int) -> UInt32 {
        data.dropFirst(offset).prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) }
    }

    // MARK: - Packages

    /// Signed by a console, by Xbox Live, or by Microsoft for discs.
    private static let signatures = ["CON ", "LIVE", "PIRS"].map { Data($0.utf8) }
    private static let kindOffset = 0x344
    private static let nameOffset = 0x411, titleOffset = 0x1691
    private static let textLength = 0x80
    private static let headLength = titleOffset + textLength
    /// Xbox 360 titles, Games on Demand, demos, game titles, Xbox Live
    /// Arcade and community games.
    private static let gameKinds: Set<UInt32> = [0x1000, 0x7000, 0x8_0000, 0xA_0000, 0xD_0000, 0x200_0000]

    func package(at url: URL) -> XboxPackage? {
        guard let head = part(of: url, at: 0, count: Self.headLength), head.count == Self.headLength,
              Self.signatures.contains(where: head.starts) else { return nil }
        let kind = head[Self.kindOffset ..< Self.kindOffset + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return XboxPackage(
            isGame: Self.gameKinds.contains(kind),
            title: Self.text(in: head, at: Self.nameOffset) ?? Self.text(in: head, at: Self.titleOffset)
        )
    }

    private static func text(in data: Data, at offset: Int) -> String? {
        let bytes = Array(data[offset ..< offset + textLength])
        let units = stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1]) }
        let text = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// A new copy, whose bytes count from 0.
    private func part(of url: URL, at offset: UInt64, count: Int) -> Data? {
        (try? files.readPart(of: url, at: offset, count: count)).map { Data($0) }
    }
}
