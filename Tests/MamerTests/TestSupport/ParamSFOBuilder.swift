import Foundation

/// Builds PARAM.SFO bytes in the real layout: header, 16-byte index
/// entries (key offset, format, length, max length, data offset), key
/// table, then a data table where each value takes its max length.
enum ParamSFOBuilder {
    struct Entry {
        let key: String
        let value: String
        /// Reserved bytes in the data table; real files reserve more than
        /// the value needs (e.g. 0x80 for TITLE).
        var maxLength: Int? = nil
    }

    static func build(_ entries: [Entry]) -> Data {
        var keyTable: [UInt8] = []
        var dataTable: [UInt8] = []
        var index: [UInt8] = []
        for entry in entries {
            let value = Array(entry.value.utf8) + [0]
            let maxLength = max(entry.maxLength ?? value.count, value.count)
            index += le16(UInt16(keyTable.count)) + le16(0x0204)
                + le32(UInt32(value.count)) + le32(UInt32(maxLength)) + le32(UInt32(dataTable.count))
            keyTable += Array(entry.key.utf8) + [0]
            dataTable += value + [UInt8](repeating: 0, count: maxLength - value.count)
        }
        while keyTable.count % 4 != 0 { keyTable.append(0) }
        let keyTableOffset = 20 + index.count
        let dataTableOffset = keyTableOffset + keyTable.count
        let header: [UInt8] = [0x00, 0x50, 0x53, 0x46, 0x01, 0x01, 0x00, 0x00]
            + le32(UInt32(keyTableOffset)) + le32(UInt32(dataTableOffset)) + le32(UInt32(entries.count))
        return Data(header + index + keyTable + dataTable)
    }

    /// A typical game SFO; nil fields are left out.
    static func game(title: String?, titleID: String?, category: String? = "DG") -> Data {
        var entries: [Entry] = []
        if let category { entries.append(Entry(key: "CATEGORY", value: category, maxLength: 4)) }
        if let title { entries.append(Entry(key: "TITLE", value: title, maxLength: 0x80)) }
        if let titleID { entries.append(Entry(key: "TITLE_ID", value: titleID, maxLength: 0x10)) }
        return build(entries)
    }

    private static func le16(_ value: UInt16) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8(value >> 8)]
    }

    private static func le32(_ value: UInt32) -> [UInt8] {
        (0 ..< 4).map { UInt8((value >> (8 * $0)) & 0xFF) }
    }
}
