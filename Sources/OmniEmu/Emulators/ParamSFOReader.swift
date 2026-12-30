import Foundation

/// Selected fields from a PlayStation 3 or 4 PARAM.SFO file: the game title (TITLE), the
/// disc serial (TITLE_ID) and the content category (CATEGORY). Enough for
/// RPCS3 folder games to show a real name instead of the folder serial,
/// and to tell an installed game from an update or game data.
struct ParamSFOData: Equatable, Sendable {
    var title: String?
    var titleID: String?
    var category: String?

    init(title: String? = nil, titleID: String? = nil, category: String? = nil) {
        self.title = title
        self.titleID = titleID
        self.category = category
    }

    /// PARAM.SFO CATEGORY values RPCS3 content uses.
    enum Category {
        /// A disc game (PS3_GAME on a disc or a disc dump).
        static let discGame = "DG"
        /// A game installed to the hard disk (PSN games).
        static let hddGame = "HG"
        /// Disc game data: updates and installed data of disc games.
        static let gameData = "GD"
    }

    /// The title made presentable, or nil when there is none. It often
    /// carries trademark signs ("The Shoot™").
    var displayTitle: String? {
        guard let title = title?
            .replacingOccurrences(of: "™", with: "")
            .replacingOccurrences(of: "®", with: "")
            .trimmingCharacters(in: .whitespaces),
            !title.isEmpty
        else { return nil }
        return DiscNaming.prettify(title)
    }
}

/// Minimal PARAM.SFO parser: header plus key/value index table. Reads only
/// the UTF-8 entries, ignoring the other data formats.
///
/// Each 16-byte index entry is: key offset (u16), data format (u16), data
/// length (u32), data max length (u32), data offset (u32), all
/// little-endian; offsets are relative to the key and data tables.
enum ParamSFOReader {
    static func read(_ data: Data) -> ParamSFOData? {
        let bytes = [UInt8](data)
        guard bytes.count >= 20 else { return nil }
        // Header: "\0PSF" magic, version 0x0101, key table offset, data
        // table offset, entry count.
        guard bytes[0] == 0x00, bytes[1] == 0x50, bytes[2] == 0x53, bytes[3] == 0x46 else { return nil }
        let keyTableOffset = Int(le32(bytes, at: 8))
        let dataTableOffset = Int(le32(bytes, at: 12))
        let entryCount = Int(le32(bytes, at: 16))
        guard keyTableOffset >= 20, dataTableOffset >= keyTableOffset else { return nil }

        var result = ParamSFOData()
        let indexSize = entryCount * 16
        guard 20 + indexSize <= bytes.count else { return nil }
        for entry in 0 ..< entryCount {
            let base = 20 + entry * 16
            let keyOffset = Int(le16(bytes, at: base))
            let dataFormat = le16(bytes, at: base + 2)
            let dataLength = Int(le32(bytes, at: base + 4))
            let dataOffset = Int(le32(bytes, at: base + 12))

            guard keyTableOffset + keyOffset < bytes.count else { continue }
            let keyStart = keyTableOffset + keyOffset
            let keyLength = bytes[keyStart...].firstIndex(of: 0).map { $0 - keyStart } ?? (bytes.count - keyStart)
            let key = String(decoding: bytes[keyStart ..< keyStart + keyLength], as: UTF8.self)

            let valueStart = dataTableOffset + dataOffset
            guard valueStart + dataLength <= bytes.count else { continue }
            let valueData = bytes[valueStart ..< valueStart + dataLength]

            // 0x0204 = UTF-8 string, null-terminated.
            guard dataFormat == 0x0204 else { continue }
            let value = String(decoding: valueData.prefix { $0 != 0 }, as: UTF8.self)
            let field = value.isEmpty ? nil : value
            switch key {
            case "TITLE": result.title = field
            case "TITLE_ID": result.titleID = field
            case "CATEGORY": result.category = field
            default: break
            }
        }
        return result
    }

    private static func le16(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        guard offset + 2 <= bytes.count else { return 0 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    private static func le32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }
}
