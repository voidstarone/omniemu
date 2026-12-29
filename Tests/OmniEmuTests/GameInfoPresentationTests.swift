import XCTest
@testable import OmniEmu

/// AppKit-free tests for the rules behind the Get Info panel.
final class GameInfoPresentationTests: XCTestCase {
    // MARK: - Genre menu

    func testGenreMenuWithoutOverrideSelectsAuto() {
        let menu = GameInfoGenreMenu(overrideGenre: nil, buckets: ["Action", "Other"])

        XCTAssertEqual(menu.options.map(\.title), ["Auto", "Action", "Other"])
        XCTAssertEqual(menu.options.map(\.genre), [nil, "Action", "Other"])
        XCTAssertEqual(menu.selectedIndex, 0)
    }

    func testGenreMenuSelectsOverriddenBucket() {
        let menu = GameInfoGenreMenu(overrideGenre: "Other", buckets: ["Action", "Other"])

        XCTAssertEqual(menu.options.count, 3)
        XCTAssertEqual(menu.selectedIndex, 2)
    }

    func testGenreMenuAddsAndSelectsCustomGenreOutsideBuckets() {
        let menu = GameInfoGenreMenu(overrideGenre: "Pinball", buckets: ["Action", "Other"])

        XCTAssertEqual(menu.options.map(\.title), ["Auto", "Pinball (custom)", "Action", "Other"])
        XCTAssertEqual(menu.options[1].genre, "Pinball")
        XCTAssertEqual(menu.selectedIndex, 1)
    }

    func testGenreMenuDefaultsToEveryKnownBucket() {
        let menu = GameInfoGenreMenu(overrideGenre: nil)

        XCTAssertEqual(menu.options.dropFirst().map(\.title), GameGenre.allBuckets)
    }

    // MARK: - Copy

    func testDetectedControllersListsSortedLabelsOrNone() {
        XCTAssertEqual(GameInfoText.detectedControllers([]), "Detected: none")
        XCTAssertEqual(
            GameInfoText.detectedControllers([.lightGun, .gamepad]),
            "Detected: Gamepad, Light Gun"
        )
    }

    func testSubtitleAndGenreHint() {
        let game = GameDefinition.fixture(emulatorID: "mame", systemTitle: "Arcade", genre: nil)

        XCTAssertEqual(GameInfoText.subtitle(for: game), "Arcade · mame")
        XCTAssertEqual(GameInfoText.genreHint(for: game), "Metadata: none")
    }

    func testYearOverrideTrimsAndClearsEmptyText() {
        XCTAssertEqual(GameInfoText.yearOverride(fromText: " 1994 "), "1994")
        XCTAssertNil(GameInfoText.yearOverride(fromText: "   "))
        XCTAssertNil(GameInfoText.yearOverride(fromText: ""))
    }

    // MARK: - Device mapping rows

    func testMappingKindsOnlyForArcadeMAMEGames() {
        let arcade = GameDefinition.fixture(emulatorID: "mame", consoleKey: "arcade", isLightGun: true)
        let softwareList = GameDefinition.fixture(emulatorID: "mame", consoleKey: "nes", isLightGun: true)
        let otherEmulator = GameDefinition.fixture(emulatorID: "pcsx2", consoleKey: "arcade", isLightGun: true)

        XCTAssertTrue(GameInfoDeviceMapping.kinds(for: arcade).contains(.lightGun))
        XCTAssertEqual(GameInfoDeviceMapping.kinds(for: softwareList), [])
        XCTAssertEqual(GameInfoDeviceMapping.kinds(for: otherEmulator), [])
    }

    func testMappingKindsAreTheGamesMappedKindsSortedByLabel() {
        let game = GameDefinition.fixture(emulatorID: "mame", consoleKey: "arcade", isLightGun: true)
        let expected = MAMEMappingResolver.mappedKinds
            .intersection(game.controllerKinds)
            .sorted { $0.label < $1.label }

        XCTAssertEqual(GameInfoDeviceMapping.kinds(for: game), expected)
    }

    // MARK: - Device pair validation

    func testAssignmentParsesValidPairForEveryMappedKind() throws {
        for kind in [ControllerKind.lightGun, .fightPad, .gamepad] {
            XCTAssertEqual(
                try GameInfoDeviceMapping.assignment(for: kind, player1Text: " 3 ", player2Text: "4"),
                MAMEDeviceAssignment(player1Index: 3, player2Index: 4),
                "\(kind)"
            )
        }
    }

    func testAssignmentIsNilWhenBothFieldsAreEmpty() throws {
        XCTAssertNil(try GameInfoDeviceMapping.assignment(for: .lightGun, player1Text: "", player2Text: "  "))
    }

    func testAssignmentIsNilForKindsOutsideTheMappingSystem() throws {
        XCTAssertNil(try GameInfoDeviceMapping.assignment(for: .wheel, player1Text: "1", player2Text: "2"))
    }

    func testAssignmentRejectsInvalidPairsWithTheSharedValidationError() {
        let invalid: [(String, String)] = [
            ("1", ""),      // half a pair
            ("", "2"),
            ("one", "2"),   // not a whole number
            ("2", "2"),     // same device for both players
            ("0", "1"),     // below MAME's first device index
        ]
        for (p1, p2) in invalid {
            XCTAssertThrowsError(
                try GameInfoDeviceMapping.assignment(for: .lightGun, player1Text: p1, player2Text: p2),
                "\(p1)/\(p2)"
            ) { error in
                XCTAssertTrue(error is PreferencesModel.ValidationError, "\(p1)/\(p2)")
                XCTAssertFalse(error.localizedDescription.isEmpty)
            }
        }
    }

    func testUpdatedSetsOnlyTheEditedKind() throws {
        var stored = MAMEGameMapping()
        stored.set(MAMEDeviceAssignment(player1Index: 1, player2Index: 2), for: .gamepad)

        let updated = try GameInfoDeviceMapping.updated(stored, kind: .lightGun, player1Text: "2", player2Text: "1")

        XCTAssertEqual(updated.lightGun, MAMEDeviceAssignment(player1Index: 2, player2Index: 1))
        XCTAssertEqual(updated.gamepad, MAMEDeviceAssignment(player1Index: 1, player2Index: 2))
        XCTAssertNil(updated.fightPad)
    }

    func testUpdatedClearsTheKindWhenBothFieldsAreEmpty() throws {
        var stored = MAMEGameMapping()
        stored.set(MAMEDeviceAssignment(player1Index: 2, player2Index: 1), for: .lightGun)

        let updated = try GameInfoDeviceMapping.updated(stored, kind: .lightGun, player1Text: "", player2Text: "")

        XCTAssertTrue(updated.isEmpty)
    }

    func testUpdatedStartsFromAnEmptyMappingWhenNoneIsStored() throws {
        let updated = try GameInfoDeviceMapping.updated(nil, kind: .fightPad, player1Text: "1", player2Text: "2")

        XCTAssertEqual(updated.fightPad, MAMEDeviceAssignment(player1Index: 1, player2Index: 2))
        XCTAssertNil(updated.lightGun)
    }

    func testUpdatedThrowsForAnInvalidPair() {
        XCTAssertThrowsError(
            try GameInfoDeviceMapping.updated(nil, kind: .gamepad, player1Text: "1", player2Text: "1")
        )
    }
}
