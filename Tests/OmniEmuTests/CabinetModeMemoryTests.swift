import AppKit
import XCTest
@testable import OmniEmu

final class CabinetModeMemoryTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suiteName = "CabinetModeMemoryTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaultsToDesktopMode() {
        XCTAssertFalse(CabinetModeMemoryImpl(defaults: defaults).wasActive)
    }

    /// A later launch reads what the last session left behind.
    func testRemembersAcrossInstances() {
        CabinetModeMemoryImpl(defaults: defaults).wasActive = true
        XCTAssertTrue(CabinetModeMemoryImpl(defaults: defaults).wasActive)

        CabinetModeMemoryImpl(defaults: defaults).wasActive = false
        XCTAssertFalse(CabinetModeMemoryImpl(defaults: defaults).wasActive)
    }
}

@MainActor
final class CabinetWindowIsolationTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    func testHidesEveryWindowButTheCabinetAndRestoresThem() {
        let cabinet = makeWindow()
        let library = makeWindow()
        let preferences = makeWindow()
        for window in [cabinet, library, preferences] {
            window.orderFront(nil)
        }
        let isolation = CabinetWindowIsolation(visibleWindows: { [cabinet, library, preferences].filter { $0.isVisible } })

        isolation.hideAll(except: cabinet)
        XCTAssertTrue(cabinet.isVisible)
        XCTAssertFalse(library.isVisible)
        XCTAssertFalse(preferences.isVisible)

        isolation.restore()
        XCTAssertTrue(library.isVisible)
        XCTAssertTrue(preferences.isVisible)

        for window in [cabinet, library, preferences] {
            window.orderOut(nil)
        }
    }
}
