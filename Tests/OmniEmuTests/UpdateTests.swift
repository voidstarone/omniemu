import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class FakeUpdates: UpdatePreferences {
    var checksAutomatically = true
    var installsAutomatically = false
}

/// When updates may show themselves, and which builds have any.
@MainActor
final class UpdateTests: XCTestCase {
    private final class Activity: PlayActivity {
        var isPlaying = false
        private var waiting: [() -> Void] = []

        func whenNoGameRuns(_ work: @escaping () -> Void) {
            if isPlaying { waiting.append(work) } else { work() }
        }

        func endGame() {
            isPlaying = false
            waiting.forEach { $0() }
            waiting = []
        }
    }

    func testAnUpdateDoesNotInterruptAGame() {
        let activity = Activity(), courtesy = UpdateCourtesy()
        XCTAssertTrue(courtesy.mayInterrupt)
        courtesy.activity = activity
        XCTAssertTrue(courtesy.mayInterrupt)
        activity.isPlaying = true
        XCTAssertFalse(courtesy.mayInterrupt)
    }

    func testOmniEmuRestartsOnlyAfterTheGame() {
        let activity = Activity(), courtesy = UpdateCourtesy()
        courtesy.activity = activity
        activity.isPlaying = true
        var relaunches = 0
        courtesy.relaunch { relaunches += 1 }
        XCTAssertEqual(relaunches, 0)
        activity.endGame()
        XCTAssertEqual(relaunches, 1)
        courtesy.relaunch { relaunches += 1 }
        XCTAssertEqual(relaunches, 2)
    }

    func testTheMenuMentionsAnUpdateUntilItIsSeen() {
        let courtesy = UpdateCourtesy()
        XCTAssertEqual(AppMainMenu.updatesTitle(isUpdateWaiting: courtesy.isUpdateWaiting), "Check for Updates…")
        courtesy.updateHeldBack()
        XCTAssertEqual(AppMainMenu.updatesTitle(isUpdateWaiting: courtesy.isUpdateWaiting), "Update Available…")
        courtesy.updateSeen()
        XCTAssertFalse(courtesy.isUpdateWaiting)
    }

    func testOnlyAReleaseUpdatesItself() {
        XCTAssertNil(SparkleUpdaterImpl(infoDictionary: Bundle.omniEmu.infoDictionary ?? [:], courtesy: UpdateCourtesy()))
        XCTAssertFalse(SparkleUpdaterImpl.hasFeed(["SUFeedURL": ""]))
        XCTAssertFalse(SparkleUpdaterImpl.hasFeed(["SUFeedURL": "http://example.com/appcast.xml"]))
        XCTAssertTrue(SparkleUpdaterImpl.hasFeed(["SUFeedURL": "https://example.com/appcast.xml"]))
    }

    func testTheAppHoldsTheKeyAndTheSparkleLicense() throws {
        let key = try XCTUnwrap(Bundle.omniEmu.infoDictionary?["SUPublicEDKey"] as? String)
        XCTAssertEqual(Data(base64Encoded: key)?.count, 32)
        XCTAssertNotNil(Bundle.omniEmu.url(forResource: "Sparkle-LICENSE", withExtension: "txt"))
    }

    func testChoicesTakeEffectAtOnce() throws {
        let updates = FakeUpdates()
        let tab = UpdatesTabView(preferences: updates)
        let buttons = tab.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        let check = try XCTUnwrap(buttons.first), install = try XCTUnwrap(buttons.last)
        install.performClick(nil)
        XCTAssertTrue(updates.installsAutomatically)
        check.performClick(nil)
        XCTAssertFalse(updates.checksAutomatically)
        XCTAssertFalse(install.isEnabled, "nothing to install without checking")
    }
}
