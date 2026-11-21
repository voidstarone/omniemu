import XCTest
@testable import mamer

final class FavoriteStoreTests: XCTestCase {
    @MainActor
    func testCorruptFavoritesFileIsQuarantinedBeforePersist() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("favorites.json")
        let corrupt = Data("not json".utf8)
        try corrupt.write(to: url)

        let store = FavoriteStore(fileURL: url)
        XCTAssertTrue(store.names.isEmpty)

        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let quarantine = try XCTUnwrap(files.first { $0.contains(".corrupt-") })
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(quarantine)), corrupt)

        store.toggle("mame:galaga")
        XCTAssertEqual(store.names, Set(["mame:galaga"]))
        let saved = try JSONDecoder().decode([String].self, from: Data(contentsOf: url))
        XCTAssertEqual(saved, ["mame:galaga"])
    }
}
