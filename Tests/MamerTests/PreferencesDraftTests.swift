import XCTest
@testable import mamer

/// The typed drafts the Preferences tabs hand to the config builder, and
/// the Game Sources draft list.
final class PreferencesDraftTests: XCTestCase {
    func testBlankPairDetection() {
        XCTAssertTrue(MAMEMappingDraft.Pair(player1: " ", player2: "\n").isBlank)
        XCTAssertFalse(MAMEMappingDraft.Pair(player1: "1", player2: "").isBlank)
        XCTAssertTrue(MAMEMappingDraft().isBlank)
    }

    func testMergingLetsOtherTabWinPerKindAndKeepsSticksWhenBlank() {
        let controllers = MAMEMappingDraft(
            pairs: [.lightGun: .init(player1: "1", player2: "2")],
            gunSticks: .init(player1: "3", player2: "4")
        )
        let features = MAMEMappingDraft(pairs: [.fightPad: .init(player1: "5", player2: "6")])
        let merged = controllers.merging(features)
        XCTAssertEqual(merged.pair(for: .lightGun).player1, "1")
        XCTAssertEqual(merged.pair(for: .fightPad).player2, "6")
        XCTAssertEqual(merged.gunSticks.player1, "3")
        XCTAssertTrue(merged.pair(for: .gamepad).isBlank)
    }

    func testInvalidCabinetScreenIsRejectedByTheSharedRule() {
        // Calibration uses the same rule as save, so "two" never becomes screen 0.
        XCTAssertThrowsError(try PreferencesModel.cabinetScreenIndex("two"))
    }

    func testExecutableIssuesUseInjectedCheck() {
        let usable = EmulatorConfig(id: "mame", displayName: "MAME", executable: "/ok")
        let missing = EmulatorConfig(id: "pcsx2", displayName: "PCSX2", executable: "/nope")
        let unset = EmulatorConfig(id: "duckstation", displayName: "Duck", executable: "")
        let issues = PreferencesModel.executableIssues(
            emulators: [usable, missing, unset],
            isExecutable: { $0 == "/ok" }
        )
        XCTAssertEqual(issues, [
            "PCSX2: /nope is missing or not executable",
            "Duck: no executable selected",
        ])
    }

    @MainActor
    func testEmulatorDraftSelectionAndRemoval() {
        let draft = SourcesEmulatorDraft()
        draft.replaceEmulators([
            EmulatorConfig(id: "mame", displayName: "MAME", executable: "/m"),
            EmulatorConfig(id: "pcsx2", displayName: "PCSX2", executable: "/p"),
        ])
        XCTAssertNil(draft.selectedIndex)
        XCTAssertEqual(draft.selectionAfterReload(requesting: 9), 0)
        draft.select(1)
        let result = draft.removeSelected()
        XCTAssertEqual(result?.removed.id, "pcsx2")
        XCTAssertEqual(result?.nextSelection, 0)
        XCTAssertNil(draft.selectedIndex)
    }

    @MainActor
    func testEmulatorDraftMediaDirectories() {
        let draft = SourcesEmulatorDraft()
        draft.replaceEmulators([EmulatorConfig(id: "mame", displayName: "MAME", executable: "/m")])
        XCTAssertNil(draft.addMediaDirectories(["/a"]), "no selection, nothing added")
        draft.select(0)
        XCTAssertEqual(draft.addMediaDirectories(["/a", "/b"]), 1)
        XCTAssertTrue(draft.setMediaGroup("  snes ", at: 0))
        XCTAssertEqual(draft.mediaValue(row: 0, column: "group"), "snes")
        XCTAssertTrue(draft.setMediaGroup("  ", at: 0))
        XCTAssertEqual(draft.mediaValue(row: 0, column: "group"), "")
        XCTAssertFalse(draft.removeMediaDirectory(at: 5))
        XCTAssertTrue(draft.removeMediaDirectory(at: 0))
        XCTAssertEqual(draft.mediaDirectories.map(\.path), ["/b"])
    }

    @MainActor
    func testNewEmulatorFallsBackToBackendNameAndTrims() {
        let emulator = SourcesEmulatorDraft.newEmulator(backendID: "mame", name: "  ", executable: " /x/mame ")
        XCTAssertEqual(emulator.id, "mame")
        XCTAssertEqual(emulator.displayName, PreferencesModel.backendDisplayName("mame"))
        XCTAssertEqual(emulator.executable, "/x/mame")
    }
}
