import Foundation

/// Reads PlayStation disc metadata: the game serial embedded in a disc
/// image, the title embedded in a PBP archive header, and serials embedded
/// in file names (Redump-style names sometimes carry them).
@MainActor
protocol DiscMetadataReading {
    /// Serial from the disc image itself (SYSTEM.CNF inside the ISO9660
    /// filesystem). Supports raw 2048-byte sectors and 2352-byte CD sectors.
    /// Returns nil for formats without a plain ISO9660 layout (chd, cso, cue).
    func serial(in url: URL) -> String?
    /// Title stored in the PBP header; nil when the file is not a PBP.
    func pbpTitle(in url: URL) -> String?
}

/// One disc serial, e.g. "SLUS-20915".
enum DiscSerial {
    /// Serial embedded in a file name: "Foo (SLUS-20915).iso" -> "SLUS-20915".
    static func fromFilename(_ name: String) -> String? {
        name.firstMatch(of: /([A-Z]{4})[_-](\d{3})[._-]?(\d{2})/).map { match in
            normalized(prefix: String(match.1), number: String(match.2), version: String(match.3))
        }
    }

    /// Serial from a bare string such as a folder name: "BCUS98128" ->
    /// "BCUS-98128"; nil when the string does not look like a serial.
    static func fromBare(_ value: String) -> String? {
        guard let match = value.wholeMatch(of: /([A-Z]{4})(\d{5})/) else { return nil }
        return normalized(prefix: String(match.1), number: String(match.2.prefix(3)), version: String(match.2.suffix(2)))
    }

    /// Serial from a key-like string in either common spelling:
    /// "SLUS-20915" or "SLUS_209.15" or bare "SLUS20915".
    static func fromAny(_ value: String) -> String? {
        guard let match = value.wholeMatch(of: /([A-Z]{4})[-_]?(\d{5})/) else { return nil }
        return normalized(prefix: String(match.1), number: String(match.2.prefix(3)), version: String(match.2.suffix(2)))
    }

    /// Serial from a SYSTEM.CNF boot line ("BOOT2 = cdrom0:\SLUS_209.15;1").
    static func fromSystemCNF(_ contents: String) -> String? {
        guard let match = contents.firstMatch(of: /([A-Z]{4})[_-](\d{3})[._-]?(\d{2})/) else { return nil }
        return normalized(prefix: String(match.1), number: String(match.2), version: String(match.3))
    }

    static func normalized(prefix: String, number: String, version: String) -> String {
        "\(prefix)-\(number)\(version)"
    }
}

/// Minimal ISO9660 reader: enough to find one root-level file (SYSTEM.CNF)
/// and return its contents. Skips the path table and Rock Ridge.
final class DiscMetadataReader: DiscMetadataReading {
    /// Sector size limits for the directory walk; root directories on
    /// PlayStation discs are a handful of sectors.
    private static let maxDirectoryRead: Int = 256 * 1024
    private static let maxFileRead: Int = 64 * 1024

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

    /// Detects the sector stride (2048 or 2352), then walks the root
    /// directory for SYSTEM.CNF.
    private func systemCNFContents(handle: FileHandle) -> String? {
        guard let (pvdOffset, stride) = pvdOffsetAndStride(handle: handle) else { return nil }
        // Root directory record sits at PVD offset 156: extent LBA (offset 2)
        // and data size (offset 10), both little-endian.
        try? handle.seek(toOffset: UInt64(pvdOffset))
        guard let pvd = try? handle.read(upToCount: 2048), pvd.count >= 170 else { return nil }
        let rootLBA = readLE32(pvd, at: 156 + 2)
        let rootSize = min(readLE32(pvd, at: 156 + 10), UInt32(Self.maxDirectoryRead))
        guard rootSize > 0 else { return nil }

        try? handle.seek(toOffset: sectorByteOffset(lba: rootLBA, stride: stride))
        guard let dirData = try? handle.read(upToCount: Int(rootSize)) else { return nil }
        guard let record = directoryRecord(named: "SYSTEM.CNF", in: dirData) else { return nil }

        try? handle.seek(toOffset: sectorByteOffset(lba: record.extentLBA, stride: stride))
        let fileSize = min(record.dataSize, UInt32(Self.maxFileRead))
        guard let data = try? handle.read(upToCount: Int(fileSize)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private func pvdOffsetAndStride(handle: FileHandle) -> (offset: UInt64, stride: Int)? {
        for (byteOffset, stride) in [(16 * 2048, 2048), (16 * 2352 + 16, 2352)] {
            try? handle.seek(toOffset: UInt64(byteOffset))
            guard let sector = try? handle.read(upToCount: 32) else { continue }
            // "CD001" + version byte 1.
            if sector.count >= 7,
               sector[1] == 0x43, sector[2] == 0x44, sector[3] == 0x30, sector[4] == 0x30, sector[5] == 0x31,
               sector[6] == 0x01 {
                return (UInt64(byteOffset), stride)
            }
        }
        return nil
    }

    private func sectorByteOffset(lba: UInt32, stride: Int) -> UInt64 {
        stride == 2352 ? UInt64(lba) * 2352 + 16 : UInt64(lba) * 2048
    }

    private struct DirectoryRecord {
        let extentLBA: UInt32
        let dataSize: UInt32
    }

    /// Linear scan of a directory extent for a named file record.
    private func directoryRecord(named name: String, in data: Data) -> DirectoryRecord? {
        let bytes = [UInt8](data)
        var index = 0
        while index < bytes.count {
            let length = Int(bytes[index])
            guard length > 0, index + length <= bytes.count else { break }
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
