import XCTest
@testable import OmniEmu

/// The typed drafts the Preferences tabs hand to the config builder.
final class PreferencesDraftTests: XCTestCase {
    func testBlankPairDetection() {
        XCTAssertTrue(MAMEMappingDraft.Pair(player1: " ", player2: "\n").isBlank)
        XCTAssertFalse(MAMEMappingDraft.Pair(player1: "1", player2: "").isBlank)
        XCTAssertTrue(MAMEMappingDraft().isBlank)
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
}
