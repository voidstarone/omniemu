import XCTest
@testable import OmniEmu

final class JSONFileStoreTests: XCTestCase {
    private let dir = "/fake/support"
    private var path: String { dir + "/store.json" }
    private var fs: FakeFS!
    private var store: JSONFileStore<[String]>!

    override func setUp() {
        super.setUp()
        fs = FakeFS()
        store = JSONFileStore(fileURL: URL(fileURLWithPath: path), fs: fs, label: "Test")
    }

    private func corruptFiles() throws -> [URL] {
        try fs.contentsOfDirectory(at: URL(fileURLWithPath: dir), includingPropertiesForKeys: nil, options: [])
            .filter { $0.lastPathComponent.contains(".corrupt-") }
    }

    func testMissingFileLoadsNilAndWritesNothing() {
        XCTAssertNil(store.load())
        XCTAssertFalse(fs.fileExists(atPath: path))
    }

    func testSaveThenLoadRoundTrips() {
        store.save(["a", "b"])
        XCTAssertEqual(store.load(), ["a", "b"])
    }

    func testUnchangedNormalisationDoesNotRewrite() {
        fs.write(path, #"["a","b"]"#)
        XCTAssertEqual(store.load { $0 }, ["a", "b"])
        XCTAssertEqual(fs.string(atPath: path), #"["a","b"]"#, "the file is untouched")
    }

    func testChangedNormalisationIsWrittenBack() {
        fs.write(path, #"["b","a"]"#)
        XCTAssertEqual(store.load { $0.sorted() }, ["a", "b"])
        XCTAssertEqual(store.load(), ["a", "b"], "the normalised value was persisted")
    }

    func testCorruptFileIsQuarantinedAndReportedAbsent() throws {
        fs.write(path, "not json")
        XCTAssertNil(store.load())
        XCTAssertFalse(fs.fileExists(atPath: path))
        let quarantined = try XCTUnwrap(corruptFiles().first)
        XCTAssertEqual(fs.string(atPath: quarantined.path), "not json")
    }
}
