import XCTest
@testable import mamer

final class ParamSFOReaderTests: XCTestCase {
    private func sfo(title: String?, titleID: String?) -> Data {
        let titleBytes: [UInt8] = title.map { Array($0.utf8) + [UInt8(0)] } ?? []
        let idBytes: [UInt8] = titleID.map { Array($0.utf8) + [UInt8(0)] } ?? []
        let keys = Array("TITLE\0TITLE_ID\0".utf8)

        let keyTableOffset = 20 + 2 * 16
        let dataTableOffset = keyTableOffset + keys.count

        var bytes = [UInt8](repeating: 0, count: dataTableOffset + titleBytes.count + idBytes.count)
        bytes[0] = 0x00; bytes[1] = 0x50; bytes[2] = 0x53; bytes[3] = 0x46
        bytes[4] = 0x01; bytes[5] = 0x01 // version 0x0101
        putLE32(&bytes, at: 8, value: UInt32(keyTableOffset))
        putLE32(&bytes, at: 12, value: UInt32(dataTableOffset))
        putLE32(&bytes, at: 16, value: 2)
        bytes.replaceSubrange(keyTableOffset ..< keyTableOffset + keys.count, with: keys)

        var dataOffset = 0
        func addEntry(index: Int, keyOffset: Int, length: Int, fmt: UInt16) {
            let base = 20 + index * 16
            putLE16(&bytes, at: base, value: UInt16(keyOffset))
            putLE16(&bytes, at: base + 2, value: fmt)
            putLE32(&bytes, at: base + 4, value: UInt32(length))
            putLE32(&bytes, at: base + 8, value: UInt32(dataOffset))
            dataOffset += length
        }

        addEntry(index: 0, keyOffset: 0, length: titleBytes.count, fmt: 0x0204)
        addEntry(index: 1, keyOffset: 6, length: idBytes.count, fmt: 0x0204)
        bytes.replaceSubrange(dataTableOffset ..< dataTableOffset + titleBytes.count, with: titleBytes)
        bytes.replaceSubrange(dataTableOffset + titleBytes.count ..< dataTableOffset + titleBytes.count + idBytes.count, with: idBytes)
        return Data(bytes)
    }

    private func putLE16(_ bytes: inout [UInt8], at offset: Int, value: UInt16) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
    }

    private func putLE32(_ bytes: inout [UInt8], at offset: Int, value: UInt32) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    func testReadsTitleAndTitleID() {
        let parsed = ParamSFOReader.read(sfo(title: "TIME CRISIS 4", titleID: "BLUS30483"))
        XCTAssertEqual(parsed?.title, "TIME CRISIS 4")
        XCTAssertEqual(parsed?.titleID, "BLUS30483")
    }

    func testMissingStringsReadAsNilFields() {
        let parsed = ParamSFOReader.read(sfo(title: nil, titleID: nil))
        XCTAssertEqual(parsed, ParamSFOData(title: nil, titleID: nil))
    }

    func testRejectsNonSFOData() {
        XCTAssertNil(ParamSFOReader.read(Data([0x41, 0x42, 0x43, 0x44])))
        XCTAssertNil(ParamSFOReader.read(Data()))
    }
}
