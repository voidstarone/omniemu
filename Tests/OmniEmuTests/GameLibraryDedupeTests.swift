import XCTest
@testable import OmniEmu

final class GameLibraryDedupeTests: XCTestCase {
    private func game(_ name: String, emulatorID: String = "mame", mediaPath: String? = nil) -> GameDefinition {
        GameDefinition(
            shortName: name,
            title: name,
            year: nil,
            publisher: nil,
            systemKey: "\(emulatorID):arcade",
            systemTitle: "Arcade",
            emulatorID: emulatorID,
            mediaURL: URL(fileURLWithPath: mediaPath ?? "/tmp/\(name).zip")
        )
    }

    func testSameSetInTwoDirectoriesListsOnce() {
        let entries = [
            game("pacman", mediaPath: "/Volumes/media/roms/pacman.zip"),
            game("pacman", mediaPath: "/Users/omniemu/roms/pacman.zip"),
            game("galaga"),
        ]

        let result = GameLibrary.deduped(entries)

        XCTAssertEqual(result.map(\.id), ["mame:pacman", "mame:galaga"])
        XCTAssertEqual(result[0].mediaURL.path, "/Users/omniemu/roms/pacman.zip", "the copy on this Mac")
        // Between equals the first occurrence wins, so a stable directory
        // order decides which copy is kept.
        let drives = MediaPlaces(mounted: ["/Volumes/media"])
        XCTAssertEqual(GameLibrary.deduped(entries, places: drives)[0].mediaURL.path, "/Volumes/media/roms/pacman.zip")
    }

    func testCueAndBinPairListsOnce() {
        let entries = [
            game("Gran Turismo 4", emulatorID: "pcsx2", mediaPath: "/roms/Gran Turismo 4.bin"),
            game("Gran Turismo 4", emulatorID: "pcsx2", mediaPath: "/roms/Gran Turismo 4.cue"),
        ]

        let result = GameLibrary.deduped(entries)

        XCTAssertEqual(result.count, 1)
        // Alphabetical scan order keeps the .bin data file over the .cue.
        XCTAssertEqual(result[0].mediaURL.pathExtension, "bin")
    }

    func testSameShortNameAcrossEmulatorsStaysSeparate() {
        let entries = [
            game("sonic", emulatorID: "mame"),
            game("sonic", emulatorID: "pcsx2"),
        ]

        XCTAssertEqual(GameLibrary.deduped(entries).count, 2)
    }

    func testEmptyAndUniqueInputsAreUnchanged() {
        XCTAssertEqual(GameLibrary.deduped([]), [])
        let entries = [game("pacman"), game("galaga"), game("opwolf")]
        XCTAssertEqual(GameLibrary.deduped(entries), entries)
    }
}
