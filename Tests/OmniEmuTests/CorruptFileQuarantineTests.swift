import XCTest
@testable import OmniEmu

final class CorruptFileQuarantineTests: XCTestCase {
    private let url = URL(fileURLWithPath: "/fake/dir/data.json")
    private let dir = URL(fileURLWithPath: "/fake/dir")

    private func siblings(_ fs: FakeFS) throws -> [String] {
        try fs.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: []).map(\.lastPathComponent)
    }

    func testGivenDataIsCopiedAsideAndOriginalRemoved() throws {
        let fs = FakeFS()
        fs.write(url.path, "ignored on disk")
        CorruptFileQuarantine.quarantine(fileAt: url, data: Data("payload".utf8), fs: fs)

        let names = try siblings(fs)
        XCTAssertEqual(names.count, 1)
        let name = try XCTUnwrap(names.first)
        XCTAssertTrue(name.hasPrefix("data.json.corrupt-"), name)
        XCTAssertFalse(name.contains(":"), "the timestamp must be filename-safe")
        XCTAssertEqual(fs.string(atPath: dir.appendingPathComponent(name).path), "payload")
        XCTAssertFalse(fs.fileExists(atPath: url.path))
    }

    func testNilDataRereadsTheFile() throws {
        let fs = FakeFS()
        fs.write(url.path, "on disk")
        CorruptFileQuarantine.quarantine(fileAt: url, data: nil, fs: fs)

        let name = try XCTUnwrap(siblings(fs).first)
        XCTAssertEqual(fs.string(atPath: dir.appendingPathComponent(name).path), "on disk")
        XCTAssertFalse(fs.fileExists(atPath: url.path))
    }

    func testUnreadableFileWithNoDataLeavesNothingBehind() throws {
        let fs = FakeFS()
        CorruptFileQuarantine.quarantine(fileAt: url, data: nil, fs: fs)
        XCTAssertEqual(try siblings(fs), [])
    }
}
