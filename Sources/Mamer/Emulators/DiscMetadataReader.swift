import Foundation

/// Reads PlayStation disc metadata: the game serial embedded in a disc
/// image, the title embedded in a PBP archive header, and serials embedded
/// in file names (Redump-style names sometimes carry them).
/// Not tied to an actor: reads block on disk I/O and run off the main actor.
protocol DiscMetadataReading: Sendable {
    /// Serial from the disc image itself (SYSTEM.CNF inside the ISO9660
    /// filesystem). Supports 2048-byte sectors and raw 2352-byte CD
    /// sectors in Mode 1 and Mode 2 Form 1.
    /// Returns nil for formats without a plain ISO9660 layout (chd, cso, cue).
    func serial(in url: URL) -> String?
    /// Title stored in the PBP header; nil when the file is not a PBP.
    func pbpTitle(in url: URL) -> String?
}

/// One disc serial, e.g. "SLUS-20915".
enum DiscSerial {
    /// Serial embedded in a file name: "Foo (SLUS-20915).iso" -> "SLUS-20915",
    /// or a bare title id in a tag: "Foo [NPUB30394].iso" -> "NPUB-30394".
    static func fromFilename(_ name: String) -> String? {
        serial(in: name, matching: embeddedPattern, scope: .anywhere)
            ?? serial(in: name, matching: taggedBarePattern, scope: .anywhere)
    }

    /// Serial from a bare string such as a folder name: "BCUS98128" ->
    /// "BCUS-98128"; nil when the string does not look like a serial.
    static func fromBare(_ value: String) -> String? {
        serial(in: value, matching: barePattern, scope: .whole)
    }

    /// Serial from a key-like string in any common spelling:
    /// "SLUS-20915", the disc's own "SLUS_209.15", or bare "SLUS20915".
    static func fromAny(_ value: String) -> String? {
        serial(in: value, matching: anySpellingPattern, scope: .whole)
    }

    /// Serial from a SYSTEM.CNF boot line ("BOOT2 = cdrom0:\SLUS_209.15;1").
    static func fromSystemCNF(_ contents: String) -> String? {
        serial(in: contents, matching: embeddedPattern, scope: .anywhere)
    }

    static func normalized(prefix: String, number: String, version: String) -> String {
        "\(prefix)-\(number)\(version)"
    }

    // MARK: - The one matcher

    /// Every serial pattern captures the same three groups: the four-letter
    /// prefix, the first three digits and the last two.
    private typealias SerialPattern = Regex<(Substring, Substring, Substring, Substring)>

    /// Whether a pattern may sit anywhere in the text or must be all of it.
    private enum MatchScope {
        case anywhere
        case whole
    }

    /// Separated spelling inside longer text: "SLUS-20915", "SLUS_209.15".
    /// (Computed: `Regex` is not `Sendable`, so it cannot be a static let.)
    private static var embeddedPattern: SerialPattern { /([A-Z]{4})[_-](\d{3})[._-]?(\d{2})/ }
    /// Undecorated spelling in brackets or parentheses: "[NPUB30394]".
    /// Only in a tag: loose in a name, nine characters could be a word.
    private static var taggedBarePattern: SerialPattern { /[\[(]([A-Z]{4})(\d{3})(\d{2})[\])]/ }
    /// Undecorated spelling: "BCUS98128".
    private static var barePattern: SerialPattern { /([A-Z]{4})(\d{3})(\d{2})/ }
    /// Any spelling, separators optional.
    private static var anySpellingPattern: SerialPattern { /([A-Z]{4})[-_]?(\d{3})\.?(\d{2})/ }

    private static func serial(in text: String, matching pattern: SerialPattern, scope: MatchScope) -> String? {
        let match: SerialPattern.Match?
        switch scope {
        case .anywhere: match = text.firstMatch(of: pattern)
        case .whole: match = text.wholeMatch(of: pattern)
        }
        guard let match else { return nil }
        return normalized(prefix: String(match.1), number: String(match.2), version: String(match.3))
    }
}

/// Minimal ISO9660 reader: enough to find one root-level file (SYSTEM.CNF)
/// and return its contents. Skips the path table and Rock Ridge.
final class DiscMetadataReader: DiscMetadataReading {
    /// Sector size limits for the directory walk; root directories on
    /// PlayStation discs are a handful of sectors.
    private static let maxDirectoryRead: Int = 256 * 1024
    private static let maxFileRead: Int = 64 * 1024
    /// ISO9660 logical sector size (user data per sector).
    private static let logicalSectorSize: Int = 2048

    func serial(in url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let contents = systemCNFContents(handle: handle) else { return nil }
        return DiscSerial.fromSystemCNF(contents)
    }

    func pbpTitle(in url: URL) -> String? {
        guard url.pathExtension.lowercased() == "pbp" else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // PBP header: magic (4), version (4), file offsets (8 * 4). The
        // title field is 128 bytes of UTF-8 at offset 0x30.
        try? handle.seek(toOffset: 0)
        guard let header = try? handle.read(upToCount: 0x30 + 128), header.count >= 0x30 + 128 else { return nil }
        guard header[0] == 0x00, header[1] == 0x50, header[2] == 0x42, header[3] == 0x50 else { return nil } // "\0PBP"
        let titleBytes = header[0x30 ..< 0x30 + 128].prefix { $0 != 0 }
        guard !titleBytes.isEmpty else { return nil }
        return String(decoding: titleBytes, as: UTF8.self)
    }

    // MARK: - ISO9660

    /// Where each sector's 2048 bytes of user data sit in the image file.
    private struct SectorLayout {
        /// Bytes per sector in the file.
        let stride: Int
        /// Bytes before the user data in each sector.
        let dataOffset: Int

        /// Cooked ISO: user data only.
        static let cooked = SectorLayout(stride: 2048, dataOffset: 0)
        /// Raw CD, Mode 1: 12 sync + 4 header bytes.
        static let rawMode1 = SectorLayout(stride: 2352, dataOffset: 16)
        /// Raw CD, Mode 2 Form 1 (most PlayStation CDs): 12 sync + 4
        /// header + 8 subheader bytes.
        static let rawMode2 = SectorLayout(stride: 2352, dataOffset: 24)

        static let all: [SectorLayout] = [.cooked, .rawMode1, .rawMode2]

        func byteOffset(lba: UInt32) -> UInt64 {
            UInt64(lba) * UInt64(stride) + UInt64(dataOffset)
        }
    }

    /// Detects the sector layout, then walks the root directory for
    /// SYSTEM.CNF.
    private func systemCNFContents(handle: FileHandle) -> String? {
        guard let layout = sectorLayout(handle: handle) else { return nil }
        let pvdOffset = layout.byteOffset(lba: 16)
        // Root directory record sits at PVD offset 156: extent LBA (offset 2)
        // and data size (offset 10), both little-endian.
        try? handle.seek(toOffset: UInt64(pvdOffset))
        guard let pvd = try? handle.read(upToCount: 2048), pvd.count >= 170 else { return nil }
        let rootLBA = readLE32(pvd, at: 156 + 2)
        let rootSize = min(readLE32(pvd, at: 156 + 10), UInt32(Self.maxDirectoryRead))
        guard rootSize > 0 else { return nil }

        let dirData = directoryData(handle: handle, lba: rootLBA, size: Int(rootSize), layout: layout)
        guard let record = directoryRecord(named: "SYSTEM.CNF", in: dirData) else { return nil }

        try? handle.seek(toOffset: layout.byteOffset(lba: record.extentLBA))
        let fileSize = min(record.dataSize, UInt32(Self.maxFileRead))
        guard let data = try? handle.read(upToCount: Int(fileSize)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The layout whose sector 16 holds the primary volume descriptor.
    private func sectorLayout(handle: FileHandle) -> SectorLayout? {
        for layout in SectorLayout.all {
            try? handle.seek(toOffset: layout.byteOffset(lba: 16))
            guard let sector = try? handle.read(upToCount: 32) else { continue }
            // "CD001" + version byte 1.
            if sector.count >= 7,
               sector[1] == 0x43, sector[2] == 0x44, sector[3] == 0x30, sector[4] == 0x30, sector[5] == 0x31,
               sector[6] == 0x01 {
                return layout
            }
        }
        return nil
    }

    /// Reads a directory extent one logical sector at a time. A raw
    /// 2352-byte image interleaves sync/header/ECC bytes between the
    /// 2048-byte user areas, so a multi-sector extent is not contiguous in
    /// the file. A short read ends the extent early.
    private func directoryData(handle: FileHandle, lba: UInt32, size: Int, layout: SectorLayout) -> Data {
        var data = Data()
        var sector: UInt32 = 0
        while data.count < size {
            let wanted = min(Self.logicalSectorSize, size - data.count)
            try? handle.seek(toOffset: layout.byteOffset(lba: lba &+ sector))
            guard let chunk = try? handle.read(upToCount: wanted), !chunk.isEmpty else { break }
            data.append(chunk)
            guard chunk.count == wanted else { break }
            sector += 1
        }
        return data
    }

    private struct DirectoryRecord {
        let extentLBA: UInt32
        let dataSize: UInt32
    }

    /// Linear scan of a directory extent for a named file record. Records
    /// never span a sector (ECMA-119 6.8.1.1): the tail of each sector is
    /// zero-padded, so a zero length byte means "continue at the next
    /// sector", not "end of directory".
    private func directoryRecord(named name: String, in data: Data) -> DirectoryRecord? {
        let bytes = [UInt8](data)
        var index = 0
        while index < bytes.count {
            let length = Int(bytes[index])
            guard length > 0 else {
                index = (index / Self.logicalSectorSize + 1) * Self.logicalSectorSize
                continue
            }
            guard index + length <= bytes.count else { break }
            let record = Array(bytes[index ..< index + length])
            // Name length byte lives at offset 32; a short or corrupt record
            // must degrade to "not found", never trap.
            guard record.count >= 33 else { break }
            let nameLength = Int(record[32])
            guard 33 + nameLength <= record.count else { break }
            let recordName = String(decoding: record[33 ..< 33 + nameLength], as: UTF8.self)
                .split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
            let isFile = record[25] & 0x02 == 0
            if isFile, recordName.caseInsensitiveCompare(name) == .orderedSame {
                return DirectoryRecord(
                    extentLBA: readLE32(record, at: 2),
                    dataSize: readLE32(record, at: 10)
                )
            }
            index += length
        }
        return nil
    }

    private func readLE32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    private func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[data.startIndex + offset])
            | UInt32(data[data.startIndex + offset + 1]) << 8
            | UInt32(data[data.startIndex + offset + 2]) << 16
            | UInt32(data[data.startIndex + offset + 3]) << 24
    }
}
