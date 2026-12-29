import Foundation

/// One file a zip archive holds, as its central directory records it.
public struct ZipMember: Equatable, Sendable {
    /// Path components inside the archive ("GTA8", "GTA.BAT"); DOS-made
    /// archives that separate with "\" split the same way.
    public let path: [String]
    /// Uncompressed size in bytes.
    public let size: UInt64
    /// CRC-32 of the uncompressed bytes.
    public let crc32: UInt32

    public init(path: [String], size: UInt64, crc32: UInt32) {
        self.path = path
        self.size = size
        self.crc32 = crc32
    }
}

/// Lists a zip archive's files without extracting anything: only the end
/// record and the central directory are read, so a gigabyte archive on a
/// network volume costs a few kilobytes of I/O. Not tied to an actor:
/// reads block on disk I/O and run off the main actor.
public protocol ZipDirectoryReading: Sendable {
    /// The archive's files (folders left out), or nil when `url` is not a
    /// readable zip.
    func members(ofArchive url: URL) -> [ZipMember]?
}

public struct ZipDirectoryReaderImpl: ZipDirectoryReading {
    public init() {}

    public func members(ofArchive url: URL) -> [ZipMember]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd() else { return nil }
        return ZipCentralDirectory.members(fileSize: fileSize) { offset, count in
            guard (try? handle.seek(toOffset: offset)) != nil,
                  let data = try? handle.read(upToCount: count) else { return nil }
            return [UInt8](data)
        }
    }
}

/// The zip format's directory records, parsed from bytes. Pure apart from
/// the `read` callback, so it is tested on archives built in memory.
public enum ZipCentralDirectory {
    /// Reads `count` bytes at `offset`; fewer back means the file ended.
    public typealias Read = (_ offset: UInt64, _ count: Int) -> [UInt8]?

    private static let endSignature: UInt32 = 0x0605_4B50
    private static let zip64EndSignature: UInt32 = 0x0606_4B50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    private static let entrySignature: UInt32 = 0x0201_4B50
    private static let endRecordLength = 22
    private static let zip64LocatorLength = 20
    private static let zip64EndRecordLength = 56
    private static let entryHeaderLength = 46
    /// The end record's comment runs to 64 KiB at most.
    private static let maxCommentLength = 0xFFFF
    /// A DOS game's directory is a few kilobytes; anything past this is
    /// not worth reading at scan time.
    public static let maxDirectoryLength = 32 * 1024 * 1024

    public static func members(fileSize: UInt64, read: Read) -> [ZipMember]? {
        guard let directory = locateDirectory(fileSize: fileSize, read: read),
              directory.length <= UInt64(maxDirectoryLength),
              let bytes = read(directory.offset, Int(directory.length)),
              bytes.count == Int(directory.length) else { return nil }
        return entries(in: bytes)
    }

    /// The central directory's offset and length, from the end record (or
    /// its zip64 form, for archives past 4 GiB or 65535 files).
    private static func locateDirectory(fileSize: UInt64, read: Read) -> (offset: UInt64, length: UInt64)? {
        // Archives seldom carry a comment: a short tail read finds the end
        // record in one small request (a round trip on a network volume);
        // only a long comment needs the whole 64 KiB window.
        let fullTail = endRecordLength + maxCommentLength + zip64LocatorLength
        for window in [shortTailLength, fullTail] {
            let tailLength = Int(min(fileSize, UInt64(window)))
            guard tailLength >= endRecordLength,
                  let tail = read(fileSize - UInt64(tailLength), tailLength), tail.count == tailLength else { return nil }
            if let end = endRecord(in: tail), let directory = directory(endRecordAt: end, in: tail, read: read) {
                return directory
            }
            if tailLength == fileSize || window == fullTail { return nil }
        }
        return nil
    }

    /// Bytes read first from an archive's end: the end record, its zip64
    /// locator and a short comment.
    private static let shortTailLength = 4096

    /// The last end signature in `tail`; a comment may follow it.
    private static func endRecord(in tail: [UInt8]) -> Int? {
        stride(from: tail.count - endRecordLength, through: 0, by: -1).first { le32(tail, $0) == endSignature }
    }

    private static func directory(endRecordAt end: Int, in tail: [UInt8], read: Read) -> (offset: UInt64, length: UInt64)? {
        let length = UInt64(le32(tail, end + 12))
        let offset = UInt64(le32(tail, end + 16))
        guard length == 0xFFFF_FFFF || offset == 0xFFFF_FFFF || le16(tail, end + 10) == 0xFFFF else {
            return (offset, length)
        }
        let locator = end - zip64LocatorLength
        guard locator >= 0, le32(tail, locator) == zip64LocatorSignature else { return nil }
        guard let record = read(le64(tail, locator + 8), zip64EndRecordLength),
              record.count == zip64EndRecordLength,
              le32(record, 0) == zip64EndSignature else { return nil }
        return (le64(record, 48), le64(record, 40))
    }

    /// Every file entry in central directory bytes; folder entries
    /// (names ending in a separator) are left out.
    public static func entries(in bytes: [UInt8]) -> [ZipMember]? {
        var members: [ZipMember] = []
        var position = 0
        while position + entryHeaderLength <= bytes.count, le32(bytes, position) == entrySignature {
            let flags = le16(bytes, position + 8)
            let crc = le32(bytes, position + 16)
            var size = UInt64(le32(bytes, position + 24))
            let nameLength = Int(le16(bytes, position + 28))
            let extraLength = Int(le16(bytes, position + 30))
            let commentLength = Int(le16(bytes, position + 32))
            let nameStart = position + entryHeaderLength
            let extraStart = nameStart + nameLength
            let next = extraStart + extraLength + commentLength
            guard next <= bytes.count else { return nil }
            if size == 0xFFFF_FFFF, let large = zip64Size(bytes, from: extraStart, length: extraLength) {
                size = large
            }
            let name = decodeName(Array(bytes[nameStart ..< extraStart]), utf8: flags & 0x0800 != 0)
            if !name.hasSuffix("/"), !name.hasSuffix("\\") {
                let path = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
                if !path.isEmpty {
                    members.append(ZipMember(path: path, size: size, crc32: crc))
                }
            }
            position = next
        }
        return members
    }

    /// The uncompressed size from an entry's zip64 extra field: the first
    /// value of field 0x0001 when the 32-bit size overflowed.
    private static func zip64Size(_ bytes: [UInt8], from start: Int, length: Int) -> UInt64? {
        var position = start
        while position + 4 <= start + length {
            let id = le16(bytes, position)
            let size = Int(le16(bytes, position + 2))
            if id == 0x0001, size >= 8 {
                return le64(bytes, position + 4)
            }
            position += 4 + size
        }
        return nil
    }

    /// Names are UTF-8 when the entry says so, else the DOS code page;
    /// Latin-1 reads its ASCII the same and never fails.
    private static func decodeName(_ bytes: [UInt8], utf8: Bool) -> String {
        if utf8, let name = String(bytes: bytes, encoding: .utf8) { return name }
        return String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    private static func le16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func le32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else { return 0 }
        return (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
    }

    private static func le64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= bytes.count else { return 0 }
        return (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[offset + $1]) << (8 * $1) }
    }
}
