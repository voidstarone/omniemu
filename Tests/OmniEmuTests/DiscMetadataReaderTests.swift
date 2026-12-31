import XCTest
@testable import OmniEmu

final class DiscMetadataReaderTests: XCTestCase {
    // MARK: - DiscSerial

    func testSerialFromSystemCNFLegacySeparators() {
        XCTAssertEqual(DiscSerial.fromSystemCNF("BOOT2 = cdrom0:\\SLUS_209.15;1"), "SLUS-20915")
        XCTAssertEqual(DiscSerial.fromSystemCNF("BOOT2 = cdrom0:\\SLES-005.94;1"), "SLES-00594")
        XCTAssertEqual(DiscSerial.fromSystemCNF("no serial here"), nil)
    }

    func testSerialFromFilename() {
        XCTAssertEqual(DiscSerial.fromFilename("Foo (SLUS-20915).iso"), "SLUS-20915")
        XCTAssertEqual(DiscSerial.fromFilename("Foo (SCES_123.45) (Disc 1).cue"), "SCES-12345")
        XCTAssertNil(DiscSerial.fromFilename("Foo (USA).iso"))
        XCTAssertEqual(DiscSerial.fromFilename("Beyond Good & Evil HD [NPUB30394].iso"), "NPUB-30394")
        XCTAssertNil(DiscSerial.fromFilename("ABCDE12345 Collection.iso"))
    }

    func testSerialFromBareFolderName() {
        XCTAssertEqual(DiscSerial.fromBare("BCUS98128"), "BCUS-98128")
        XCTAssertEqual(DiscSerial.fromBare("NPEB01378"), "NPEB-01378")
        XCTAssertNil(DiscSerial.fromBare("Gran Turismo"))
        XCTAssertNil(DiscSerial.fromBare("bcus98128")) // serials are uppercase
    }

    // MARK: - ISO9660 serial extraction

    /// `dataOffset` defaults to the Mode 1 header size for raw sectors;
    /// Mode 2 Form 1 adds an 8-byte subheader (24).
    private func isoImage(stride: Int, dataOffset: Int? = nil) -> Data {
        // Logical sectors laid out at <lba * stride> + data offset.
        let cnf = Array("BOOT2 = cdrom0:\\SLUS_209.15;1".utf8)
        let sectors: [Data] = stride == 2048 ? Array(repeating: Data(count: 2048), count: 16) : []
        _ = sectors

        func sector(_ lba: Int, _ fill: [UInt8]) -> Data {
            var data = [UInt8](repeating: 0, count: stride)
            let offset = dataOffset ?? (stride == 2352 ? 16 : 0)
            data.replaceSubrange(offset ..< offset + min(fill.count, stride - offset), with: fill.prefix(stride - offset))
            return Data(data)
        }

        // Sector 20: root directory with SYSTEM.CNF;1 entry.
        func dirRecord(name: String, extentLBA: UInt32, size: UInt32, isDir: Bool) -> [UInt8] {
            let nameBytes = Array(name.utf8)
            var length = 33 + nameBytes.count
            if length % 2 == 1 { length += 1 } // records pad to even length
            var record = [UInt8](repeating: 0, count: length)
            record[0] = UInt8(length)
            putLE32(&record, at: 2, value: extentLBA)
            putLE32(&record, at: 10, value: size)
            record[25] = isDir ? 0x02 : 0x00
            record[32] = UInt8(nameBytes.count)
            record.replaceSubrange(33 ..< 33 + nameBytes.count, with: nameBytes)
            return record
        }

        let rootExtent: [UInt8] = dirRecord(name: "\0", extentLBA: 20, size: 2048, isDir: true)
            + dirRecord(name: "\u{01}", extentLBA: 20, size: 2048, isDir: true)
            + dirRecord(name: "SYSTEM.CNF;1", extentLBA: 24, size: UInt32(cnf.count), isDir: false)

        // Sector 16: primary volume descriptor with root dir record at 156.
        var pvd = [UInt8](repeating: 0, count: 2048)
        pvd[1] = 0x43; pvd[2] = 0x44; pvd[3] = 0x30; pvd[4] = 0x30; pvd[5] = 0x31
        pvd[6] = 0x01
        putLE32(&pvd, at: 156 + 2, value: 20)
        putLE32(&pvd, at: 156 + 10, value: 2048)

        var image = Data()
        for lba in 0 ..< 25 {
            switch lba {
            case 16: image.append(sector(16, pvd))
            case 20: image.append(sector(20, rootExtent))
            case 24: image.append(sector(24, cnf))
            default: image.append(sector(lba, []))
            }
        }
        return image
    }

    private func putLE32(_ bytes: inout [UInt8], at offset: Int, value: UInt32) {
        bytes[offset] = UInt8(value & 0xFF)
        bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        bytes[offset + 2] = UInt8((value >> 16) & 0xFF)
        bytes[offset + 3] = UInt8((value >> 24) & 0xFF)
    }

    @MainActor
    private func write(_ data: Data, to url: URL) {
        try! RealDisk.files.writeData(data, to: url, options: [])
    }

    @MainActor
    func testReadsSerialFrom2048ByteSectorImage() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-2048.iso")
        defer { try? RealDisk.files.removeItem(at: url) }
        write(isoImage(stride: 2048), to: url)

        XCTAssertEqual(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url), "SLUS-20915")
    }

    @MainActor
    func testReadsSerialFrom2352ByteSectorImage() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-2352.iso")
        defer { try? RealDisk.files.removeItem(at: url) }
        write(isoImage(stride: 2352), to: url)

        XCTAssertEqual(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url), "SLUS-20915")
    }

    /// MODE2/2352 bin (Time Crisis 2): user data after a 24-byte header.
    @MainActor
    func testReadsSerialFromMode2RawSectorImage() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-mode2.bin")
        defer { try? RealDisk.files.removeItem(at: url) }
        write(isoImage(stride: 2352, dataOffset: 24), to: url)

        XCTAssertEqual(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url), "SLUS-20915")
    }

    @MainActor
    func testGarbageFileYieldsNoSerial() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-garbage.iso")
        defer { try? RealDisk.files.removeItem(at: url) }
        try RealDisk.files.writeData(Data(repeating: 0x41, count: 100 * 2048), to: url, options: [])

        XCTAssertNil(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url))
    }

    @MainActor
    func testCorruptShortDirectoryRecordYieldsNoSerial() throws {
        // Valid PVD and stride, but the root directory extent starts with a
        // record claiming length 10 (too short to hold the name-length byte
        // at offset 32). Must degrade to nil, not trap.
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-short-record.iso")
        defer { try? RealDisk.files.removeItem(at: url) }

        func sector(_ lba: Int, _ fill: [UInt8]) -> Data {
            var data = [UInt8](repeating: 0, count: 2048)
            data.replaceSubrange(0 ..< min(fill.count, 2048), with: fill.prefix(2048))
            return Data(data)
        }

        var pvd = [UInt8](repeating: 0, count: 2048)
        pvd[1] = 0x43; pvd[2] = 0x44; pvd[3] = 0x30; pvd[4] = 0x30; pvd[5] = 0x31
        pvd[6] = 0x01
        putLE32(&pvd, at: 156 + 2, value: 20)
        putLE32(&pvd, at: 156 + 10, value: 2048)

        var root = [UInt8](repeating: 0, count: 2048)
        root[0] = 10 // record length 10: short, corrupt
        root[1] = 0x00

        var image = Data()
        for lba in 0 ..< 21 {
            switch lba {
            case 16: image.append(sector(16, pvd))
            case 20: image.append(sector(20, root))
            default: image.append(sector(lba, []))
            }
        }
        write(image, to: url)

        XCTAssertNil(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url))
    }

    @MainActor
    func testMissingFileYieldsNoSerial() {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-missing.iso")
        XCTAssertNil(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url))
    }

    // MARK: - PBP titles

    @MainActor
    func testReadsPBPHeaderTitle() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test.pbp")
        defer { try? RealDisk.files.removeItem(at: url) }

        var bytes = [UInt8](repeating: 0, count: 0x30 + 128)
        bytes[0] = 0x00; bytes[1] = 0x50; bytes[2] = 0x42; bytes[3] = 0x50
        let title = Array("Final Fantasy VII".utf8)
        bytes.replaceSubrange(0x30 ..< 0x30 + title.count, with: title)
        try RealDisk.files.writeData(Data(bytes), to: url, options: [])

        XCTAssertEqual(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).pbpTitle(in: url), "Final Fantasy VII")
    }

    @MainActor
    func testPBPTitleRequiresPBPExtension() throws {
        let url = RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test.iso")
        defer { try? RealDisk.files.removeItem(at: url) }
        try RealDisk.files.writeData(Data([0x00, 0x50, 0x42, 0x50]), to: url, options: [])

        XCTAssertNil(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).pbpTitle(in: url))
    }

    // MARK: - Dotted serial keys

    /// Regression: the doc comment promised the disc's own "SLUS_209.15"
    /// spelling, but the pattern rejected the dot.
    func testSerialFromAnySpelling() {
        XCTAssertEqual(DiscSerial.fromAny("SLUS-20915"), "SLUS-20915")
        XCTAssertEqual(DiscSerial.fromAny("SLUS_209.15"), "SLUS-20915")
        XCTAssertEqual(DiscSerial.fromAny("SLUS20915"), "SLUS-20915")
        XCTAssertNil(DiscSerial.fromAny("Time Crisis 3"))
        XCTAssertNil(DiscSerial.fromAny("SLUS-20915 (USA)"), "only a whole-string serial counts")
    }

    // MARK: - Multi-sector directories

    /// An image whose root directory spans two sectors (LBA 20-21). The
    /// first sector holds ".", ".." and one file, then zero padding to the
    /// sector end (records never span sectors); SYSTEM.CNF sits in the
    /// second sector.
    private func multiSectorDirectoryImage(stride: Int) -> Data {
        let cnf = Array("BOOT2 = cdrom0:\\SLUS_209.15;1".utf8)

        func sector(_ fill: [UInt8]) -> Data {
            var data = [UInt8](repeating: 0, count: stride)
            let offset = stride == 2352 ? 16 : 0
            data.replaceSubrange(offset ..< offset + fill.count, with: fill)
            return Data(data)
        }

        func dirRecord(name: String, extentLBA: UInt32, size: UInt32, isDir: Bool) -> [UInt8] {
            let nameBytes = Array(name.utf8)
            var length = 33 + nameBytes.count
            if length % 2 == 1 { length += 1 }
            var record = [UInt8](repeating: 0, count: length)
            record[0] = UInt8(length)
            putLE32(&record, at: 2, value: extentLBA)
            putLE32(&record, at: 10, value: size)
            record[25] = isDir ? 0x02 : 0x00
            record[32] = UInt8(nameBytes.count)
            record.replaceSubrange(33 ..< 33 + nameBytes.count, with: nameBytes)
            return record
        }

        let firstSector: [UInt8] = dirRecord(name: "\0", extentLBA: 20, size: 4096, isDir: true)
            + dirRecord(name: "\u{01}", extentLBA: 20, size: 4096, isDir: true)
            + dirRecord(name: "README.TXT;1", extentLBA: 23, size: 0, isDir: false)
        let secondSector = dirRecord(name: "SYSTEM.CNF;1", extentLBA: 24, size: UInt32(cnf.count), isDir: false)

        var pvd = [UInt8](repeating: 0, count: 2048)
        pvd[1] = 0x43; pvd[2] = 0x44; pvd[3] = 0x30; pvd[4] = 0x30; pvd[5] = 0x31
        pvd[6] = 0x01
        putLE32(&pvd, at: 156 + 2, value: 20)
        putLE32(&pvd, at: 156 + 10, value: 4096)

        var image = Data()
        for lba in 0 ..< 25 {
            switch lba {
            case 16: image.append(sector(pvd))
            case 20: image.append(sector(firstSector))
            case 21: image.append(sector(secondSector))
            case 24: image.append(sector(cnf))
            default: image.append(sector([]))
            }
        }
        return image
    }

    private func uniqueImageURL() -> URL {
        RealDisk.files.temporaryDirectory.appendingPathComponent("omniemu-test-\(UUID().uuidString).iso")
    }

    /// Regression: a zero length byte ended the scan, so every entry after
    /// the first sector of a multi-sector directory was missed.
    @MainActor
    func testFindsSystemCNFInSecondDirectorySector2048() throws {
        let url = uniqueImageURL()
        defer { try? RealDisk.files.removeItem(at: url) }
        try RealDisk.files.writeData(multiSectorDirectoryImage(stride: 2048), to: url, options: [])

        XCTAssertEqual(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url), "SLUS-20915")
    }

    /// Raw 2352-byte sectors: the two directory sectors are not contiguous
    /// in the file (header and ECC bytes sit between their user areas).
    @MainActor
    func testFindsSystemCNFInSecondDirectorySector2352() throws {
        let url = uniqueImageURL()
        defer { try? RealDisk.files.removeItem(at: url) }
        try RealDisk.files.writeData(multiSectorDirectoryImage(stride: 2352), to: url, options: [])

        XCTAssertEqual(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url), "SLUS-20915")
    }

    /// A directory whose size claims more sectors than the image holds must
    /// degrade to nil, not trap.
    @MainActor
    func testTruncatedMultiSectorDirectoryYieldsNoSerial() throws {
        let url = uniqueImageURL()
        defer { try? RealDisk.files.removeItem(at: url) }
        try RealDisk.files.writeData(multiSectorDirectoryImage(stride: 2048).prefix(21 * 2048), to: url, options: [])

        XCTAssertNil(DiscMetadataReader(files: ISO9660FileReaderImpl(), parts: RealDisk.files).serial(in: url))
    }
}
