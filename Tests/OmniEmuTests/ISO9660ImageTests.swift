import XCTest
@testable import OmniEmu

/// Builds cooked (2048-byte sector) ISO9660 images holding files at the
/// root or one directory down, the layouts PlayStation discs use.
enum ISO9660Builder {
    static func image(files: [String: Data]) -> Data {
        let sector = 2048
        // Layout: PVD at 16, root directory at 18, one sector per
        // subdirectory after it, then each file on its own sectors.
        let directories = Array(Set(files.keys.compactMap { $0.split(separator: "/").dropLast().first.map(String.init) })).sorted()
        var nextLBA = 19 + directories.count
        var fileLBA: [String: Int] = [:]
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            fileLBA[path] = nextLBA
            nextLBA += max(1, (data.count + sector - 1) / sector)
        }

        func record(_ name: String, lba: Int, size: Int, isDirectory: Bool) -> [UInt8] {
            let nameBytes = Array(name.utf8)
            var length = 33 + nameBytes.count
            if length % 2 == 1 { length += 1 }
            var bytes = [UInt8](repeating: 0, count: length)
            bytes[0] = UInt8(length)
            putLE32(&bytes, at: 2, UInt32(lba))
            putLE32(&bytes, at: 10, UInt32(size))
            bytes[25] = isDirectory ? 0x02 : 0
            bytes[32] = UInt8(nameBytes.count)
            bytes.replaceSubrange(33 ..< 33 + nameBytes.count, with: nameBytes)
            return bytes
        }

        func directory(lba: Int, parent: Int, entries: [[UInt8]]) -> [UInt8] {
            record("\0", lba: lba, size: sector, isDirectory: true)
                + record("\u{01}", lba: parent, size: sector, isDirectory: true)
                + entries.flatMap { $0 }
        }

        var image = [UInt8](repeating: 0, count: nextLBA * sector)
        func put(_ bytes: [UInt8], at lba: Int) {
            image.replaceSubrange(lba * sector ..< lba * sector + bytes.count, with: bytes)
        }

        var pvd = [UInt8](repeating: 0, count: sector)
        pvd.replaceSubrange(1 ..< 7, with: Array("CD001".utf8) + [1])
        putLE32(&pvd, at: 156 + 2, 18)
        putLE32(&pvd, at: 156 + 10, UInt32(sector))
        put(pvd, at: 16)

        var rootEntries: [[UInt8]] = []
        for (index, name) in directories.enumerated() {
            let lba = 19 + index
            rootEntries.append(record(name, lba: lba, size: sector, isDirectory: true))
            let children = files.keys.filter { $0.hasPrefix("\(name)/") }.sorted().map { path in
                record("\(path.dropFirst(name.count + 1));1", lba: fileLBA[path]!, size: files[path]!.count, isDirectory: false)
            }
            put(directory(lba: lba, parent: 18, entries: children), at: lba)
        }
        for path in files.keys.sorted() where !path.contains("/") {
            rootEntries.append(record("\(path);1", lba: fileLBA[path]!, size: files[path]!.count, isDirectory: false))
        }
        put(directory(lba: 18, parent: 18, entries: rootEntries), at: 18)
        for (path, data) in files {
            put([UInt8](data), at: fileLBA[path]!)
        }
        return Data(image)
    }

    private static func putLE32(_ bytes: inout [UInt8], at offset: Int, _ value: UInt32) {
        for index in 0 ..< 4 {
            bytes[offset + index] = UInt8((value >> (8 * UInt32(index))) & 0xFF)
        }
    }
}

final class ISO9660ImageTests: XCTestCase {
    private var url: URL!

    override func setUpWithError() throws {
        url = RealDisk.files.temporaryDirectory.appendingPathComponent("ISO9660ImageTests-\(UUID().uuidString).iso")
    }

    override func tearDownWithError() throws {
        try? RealDisk.files.removeItem(at: url)
    }

    func testReadsFilesInSubdirectoriesCaseInsensitively() throws {
        let icon = Data([0x89, 0x50, 0x4E, 0x47]) + Data(repeating: 7, count: 5000)
        try ISO9660Builder.image(files: [
            "PS3_DISC.SFB": Data("SFB".utf8),
            "PS3_GAME/ICON0.PNG": icon,
            "PS3_GAME/PARAM.SFO": Data("SFO".utf8),
        ]).write(to: url)
        let reader = ISO9660FileReaderImpl()

        XCTAssertEqual(reader.contents(ofFile: "PS3_GAME/ICON0.PNG", inImage: url, maxBytes: 1 << 20), icon)
        XCTAssertEqual(reader.contents(ofFile: "ps3_game/param.sfo", inImage: url, maxBytes: 1 << 20), Data("SFO".utf8))
        XCTAssertEqual(reader.contents(ofFile: "PS3_DISC.SFB", inImage: url, maxBytes: 1 << 20), Data("SFB".utf8))
    }

    func testMissingOversizedAndDirectoryPathsYieldNothing() throws {
        try RealDisk.files.writeData(ISO9660Builder.image(files: ["PS3_GAME/PIC1.PNG": Data(repeating: 1, count: 4096)]), to: url, options: [])
        let reader = ISO9660FileReaderImpl()

        XCTAssertNil(reader.contents(ofFile: "PS3_GAME/ICON0.PNG", inImage: url, maxBytes: 1 << 20))
        XCTAssertNil(reader.contents(ofFile: "PS3_GAME/PIC1.PNG", inImage: url, maxBytes: 1024))
        XCTAssertNil(reader.contents(ofFile: "PS3_GAME", inImage: url, maxBytes: 1 << 20))
        XCTAssertNil(reader.contents(ofFile: "PIC1.PNG/PS3_GAME", inImage: url, maxBytes: 1 << 20))
    }

    func testLocalMediaClientServesDiscFilesAndLocalFilesAndForwardsTheRest() async throws {
        let png = MetadataFixtures.png
        try RealDisk.files.writeData(ISO9660Builder.image(files: ["PS3_GAME/ICON0.PNG": png]), to: url, options: [])
        let remote = StubHTTPClient(["https://example.com/a.png": .ok(png)])
        let client = LocalMediaHTTPClient(remote: remote, fs: RealDisk.files, discFiles: ISO9660FileReaderImpl())

        let inside = try XCTUnwrap(DiscFileURL.make(image: url, file: "PS3_GAME/ICON0.PNG"))
        let missing = try XCTUnwrap(DiscFileURL.make(image: url, file: "PS3_GAME/PIC1.PNG"))
        let responseInside = await client.get(inside)
        let responseMissing = await client.get(missing)
        let responseFile = await client.get(url)
        let responseNoFile = await client.get(url.appendingPathExtension("gone"))
        let responseRemote = await client.get(URL(string: "https://example.com/a.png")!)

        XCTAssertEqual(responseInside, .ok(png))
        XCTAssertEqual(responseMissing, .status(404))
        XCTAssertEqual(responseFile, .ok(try RealDisk.files.readData(from: url)))
        XCTAssertEqual(responseNoFile, .status(404))
        XCTAssertEqual(responseRemote, .ok(png))
        XCTAssertEqual(remote.requestedURLs, ["https://example.com/a.png"])
    }

    func testDiscFileURLRoundTripsPathsWithSpacesAndSymbols() throws {
        let image = URL(fileURLWithPath: "/Volumes/media/Beyond Good & Evil HD [NPUB30394]#1.iso")
        let made = try XCTUnwrap(DiscFileURL.make(image: image, file: "PS3_GAME/ICON0.PNG"))
        let parsed = try XCTUnwrap(DiscFileURL.parse(made))
        XCTAssertEqual(parsed.image.path, image.path)
        XCTAssertEqual(parsed.file, "PS3_GAME/ICON0.PNG")
        XCTAssertNil(DiscFileURL.parse(URL(string: "https://example.com/?file=x")!))
    }
}
