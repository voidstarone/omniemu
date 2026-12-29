import XCTest
@testable import OmniEmu

final class GameLibraryCountsTests: XCTestCase {
    private func game(
        _ name: String,
        favorite: Bool = false,
        lightGun: Bool = false,
        bios: Bool = false
    ) -> GameDefinition {
        GameDefinition(
            shortName: name,
            title: name,
            year: nil,
            publisher: nil,
            systemKey: "mame:arcade",
            systemTitle: "Arcade",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: "/tmp/\(name).zip"),
            isLightGun: lightGun,
            isBios: bios,
            isFavorite: favorite
        )
    }

    func testCountsMatchSidebarSemantics() {
        let entries = [
            game("galaga", favorite: true),
            game("opwolf", lightGun: true),
            game("pacman"),
            game("neogeo", favorite: true, bios: true),
        ]

        let counts = GameLibrary.counts(for: entries)

        // BIOS entries are excluded from the playable total but still count
        // as favorites, matching the previous sidebar filters.
        XCTAssertEqual(counts.playable, 3)
        XCTAssertEqual(counts.favorites, 2)
        XCTAssertEqual(counts.lightGuns, 1)
    }

    func testEmptyLibraryCountsAreZero() {
        XCTAssertEqual(
            GameLibrary.counts(for: []),
            GameLibrary.Counts(playable: 0, favorites: 0, lightGuns: 0)
        )
    }
}
