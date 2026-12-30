import LibretroPlayerLib
@testable import PlayerControl
import XCTest

final class PerformanceTuningTests: XCTestCase {
    private let tuning = PerformanceTuning(
        "test", effect: .atOnce, balanced: ["scale": "2", "filter": "on"], quality: ["scale": "4"]
    )

    private func options(_ arguments: [String]) throws -> PlayerOptions {
        try PlayerOptions(
            arguments: ["--core", "/c.dylib", "--game", "/g.iso"] + arguments, support: URL(fileURLWithPath: "/support")
        )
    }

    func testEachPresetUndoesTheOther() {
        XCTAssertEqual(tuning.coreOptions(for: .quality), ["scale": "4", "filter": "on"])
        XCTAssertEqual(tuning.coreOptions(for: .balanced), ["scale": "2", "filter": "on"])
    }

    func testAPresetTheCoreLacksIsTheUsualOne() {
        XCTAssertEqual(tuning.presets, [.balanced, .quality])
        XCTAssertEqual(tuning.offered(.performance), .balanced)
        XCTAssertEqual(tuning.coreOptions(for: .performance), tuning.coreOptions(for: .balanced))
    }

    /// The options of guns, multitaps and linked boards arrive the same way.
    func testWhatAGameNeedsWinsAtTheStartAndLater() throws {
        var options = try options(["--performance", "pcee2", "--option", "pcsx2_upscale_multiplier=2"])
        options.tune(for: .quality)
        XCTAssertEqual(options.coreOptions["pcsx2_upscale_multiplier"], "2")
        XCTAssertEqual(options.coreOptions["pcsx2_anisotropic_filtering"], "16")
        for preset in PerformancePreset.allCases {
            let later = try XCTUnwrap(options.performance?.coreOptions(for: preset))
            XCTAssertNil(later["pcsx2_upscale_multiplier"])
            XCTAssertNotNil(later["pcsx2_anisotropic_filtering"])
        }
    }

    func testACoreWithoutPresetsIsLeftAlone() throws {
        var options = try options(["--option", "a=b"])
        options.tune(for: .quality)
        XCTAssertNil(options.performance)
        XCTAssertEqual(options.coreOptions, ["a": "b"])
        XCTAssertThrowsError(try self.options(["--performance", "unheard-of"])) {
            XCTAssertEqual($0 as? PlayerOptions.ParseError, .malformed("--performance unheard-of"))
        }
    }

    func testTuningsAreWhole() {
        XCTAssertEqual(Set(PerformanceTuning.all.map(\.name)).count, PerformanceTuning.all.count)
        for tuning in PerformanceTuning.all {
            XCTAssertGreaterThan(tuning.presets.count, 1, tuning.name)
            for preset in tuning.presets where preset != .balanced {
                XCTAssertNotEqual(tuning.coreOptions(for: preset), tuning.coreOptions(for: .balanced), tuning.name)
            }
        }
    }
}
