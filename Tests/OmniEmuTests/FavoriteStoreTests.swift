import XCTest
@testable import OmniEmu

final class FavoriteStoreTests: XCTestCase {
    private let fs = FakeFS(strict: true)
    @MainActor
    func testCorruptFavoritesFileIsQuarantinedBeforePersist() throws {
        let dir = fs.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fs.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fs.removeItem(at: dir) }

        let url = dir.appendingPathComponent("favorites.json")
        let corrupt = Data("not json".utf8)
        try fs.writeData(corrupt, to: url, options: [])

        let store = FavoriteStore(paths: .fixture, fileURL: url, fs: fs)
        XCTAssertTrue(store.names.isEmpty)

        let files = try fs.names(in: dir)
        let quarantine = try XCTUnwrap(files.first { $0.contains(".corrupt-") })
        XCTAssertEqual(try fs.readData(from: dir.appendingPathComponent(quarantine)), corrupt)

        store.toggle("mame:galaga")
        XCTAssertEqual(store.names, Set(["mame:galaga"]))
        let saved = try JSONDecoder().decode([String].self, from: fs.readData(from: url))
        XCTAssertEqual(saved, ["mame:galaga"])
    }
}
