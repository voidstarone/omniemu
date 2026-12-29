import Foundation

/// Reads files out of a disc image's ISO9660 filesystem by path, without
/// mounting it: "SYSTEM.CNF" on a PlayStation CD, "PS3_GAME/ICON0.PNG" on a
/// PS3 disc. Supports 2048-byte sectors and raw 2352-byte CD sectors in
/// Mode 1 and Mode 2 Form 1. Skips the path table and Rock Ridge.
/// Not tied to an actor: reads block on disk I/O and run off the main actor.
protocol DiscFileReading: Sendable {
    /// The file's bytes, or nil when the image has no such file, is not
    /// plain ISO9660, or the file is larger than `maxBytes`.
    func contents(ofFile path: String, inImage url: URL, maxBytes: Int) -> Data?
}

struct ISO9660FileReaderImpl: DiscFileReading {
    func contents(ofFile path: String, inImage url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return ISO9660Image(handle: handle)?.contents(ofFile: path, maxBytes: maxBytes)
    }
}

/// One open image: its sector layout and root directory, found once.
struct ISO9660Image {
    /// Directories on PlayStation discs are a handful of sectors.
    private static let maxDirectoryRead = 256 * 1024
    /// ISO9660 logical sector size (user data per sector).
    private static let logicalSectorSize = 2048

    private let handle: FileHandle
    private let layout: SectorLayout
    private let root: DirectoryRecord

    /// Nil when sector 16 holds no primary volume descriptor in any layout.
    init?(handle: FileHandle) {
        guard let layout = Self.sectorLayout(handle: handle) else { return nil }
        // Root directory record sits at PVD offset 156: extent LBA (offset 2)
        // and data size (offset 10), both little-endian.
        try? handle.seek(toOffset: layout.byteOffset(lba: 16))
        guard let pvd = try? handle.read(upToCount: 2048), pvd.count >= 170 else { return nil }
        let pvdBytes = [UInt8](pvd)
        let root = DirectoryRecord(
            extentLBA: Self.readLE32(pvdBytes, at: 156 + 2),
            dataSize: Self.readLE32(pvdBytes, at: 156 + 10),
            isDirectory: true
        )
        guard root.dataSize > 0 else { return nil }
        self.handle = handle
        self.layout = layout
        self.root = root
    }

    /// Walks `path` ("PS3_GAME/PARAM.SFO") from the root directory, names
    /// matched case-insensitively and without their ";1" version.
    func contents(ofFile path: String, maxBytes: Int) -> Data? {
        let components = path.split(separator: "/").map(String.init)
        guard let fileName = components.last else { return nil }
        var directory = root
        for name in components.dropLast() {
            guard let next = record(named: name, in: directory), next.isDirectory else { return nil }
            directory = next
        }
        guard let file = record(named: fileName, in: directory), !file.isDirectory,
              file.dataSize <= UInt32(clamping: maxBytes)
        else { return nil }
        return extentData(lba: file.extentLBA, size: Int(file.dataSize))
    }

    // MARK: - Layout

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

        var isCooked: Bool { stride == ISO9660Image.logicalSectorSize }

        func byteOffset(lba: UInt32) -> UInt64 {
            UInt64(lba) * UInt64(stride) + UInt64(dataOffset)
        }
    }

    /// The layout whose sector 16 holds the primary volume descriptor.
    private static func sectorLayout(handle: FileHandle) -> SectorLayout? {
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

    // MARK: - Extents

    /// Reads an extent. A cooked image stores it contiguously; a raw
    /// 2352-byte image interleaves sync/header/ECC bytes between the
    /// 2048-byte user areas, so it is read one logical sector at a time.
    /// A short read ends the extent early.
    private func extentData(lba: UInt32, size: Int) -> Data {
        if layout.isCooked {
            try? handle.seek(toOffset: layout.byteOffset(lba: lba))
            return (try? handle.read(upToCount: size)) ?? Data()
        }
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

    // MARK: - Directories

    private struct DirectoryRecord {
        let extentLBA: UInt32
        let dataSize: UInt32
        let isDirectory: Bool
    }

    private func record(named name: String, in directory: DirectoryRecord) -> DirectoryRecord? {
        let size = min(Int(directory.dataSize), Self.maxDirectoryRead)
        return Self.record(named: name, in: extentData(lba: directory.extentLBA, size: size))
    }

    /// Linear scan of a directory extent for a named record. Records never
    /// span a sector (ECMA-119 6.8.1.1): the tail of each sector is
    /// zero-padded, so a zero length byte means "continue at the next
    /// sector", not "end of directory".
    private static func record(named name: String, in data: Data) -> DirectoryRecord? {
        let bytes = [UInt8](data)
        var index = 0
        while index < bytes.count {
            let length = Int(bytes[index])
            guard length > 0 else {
                index = (index / logicalSectorSize + 1) * logicalSectorSize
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
            if recordName.caseInsensitiveCompare(name) == .orderedSame {
                return DirectoryRecord(
                    extentLBA: readLE32(record, at: 2),
                    dataSize: readLE32(record, at: 10),
                    isDirectory: record[25] & 0x02 != 0
                )
            }
            index += length
        }
        return nil
    }

    private static func readLE32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }
}
