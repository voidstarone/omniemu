import Foundation

/// Selected fields from a PS3 PARAM.SFO file: the game title (TITLE) and
/// the disc serial (TITLE_ID). Enough for RPCS3 folder games to show a real
/// name instead of the folder serial.
struct ParamSFOData: Equatable, Sendable {
    var title: String?
    var titleID: String?
}

/// Minimal PARAM.SFO parser: header plus key/value index table. Reads only
/// the UTF-8 entries, ignoring the other data formats.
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
            let dataOffset = Int(le32(bytes, at: base + 8))

            guard keyTableOffset + keyOffset < bytes.count else { continue }
            let keyStart = keyTableOffset + keyOffset
            let keyLength = bytes[keyStart...].firstIndex(of: 0).map { $0 - keyStart } ?? (bytes.count - keyStart)
            let key = String(decoding: bytes[keyStart ..< keyStart + keyLength], as: UTF8.self)

            let valueStart = dataTableOffset + dataOffset
            guard valueStart + dataLength <= bytes.count else { continue }
            let valueData = bytes[valueStart ..< valueStart + dataLength]

            // 0x0204 = UTF-8 string, null-terminated.
            if dataFormat == 0x0204 {
                let value = String(decoding: valueData.prefix { $0 != 0 }, as: UTF8.self)
                if key == "TITLE" { result.title = value.isEmpty ? nil : value }
                if key == "TITLE_ID" { result.titleID = value.isEmpty ? nil : value }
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
