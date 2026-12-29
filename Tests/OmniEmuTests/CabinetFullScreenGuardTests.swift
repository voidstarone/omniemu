import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class CabinetFullScreenGuardTests: XCTestCase {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        return window
    }

    func testWindowStaysInvisibleWhileWaitingForActivation() {
        let window = makeWindow()
        let guardian = CabinetFullScreenGuard(window: window, app: FakeApp(), notifications: NotificationCenter())
        guardian.enter()
        XCTAssertEqual(window.alphaValue, 0, "never shown outside full screen")
        XCTAssertFalse(window.styleMask.contains(.fullScreen), "no request while the app is inactive")
        guardian.cancel()
    }

    func testCancelMakesTheWindowOpaqueAgain() {
        let window = makeWindow()
        let guardian = CabinetFullScreenGuard(window: window, app: FakeApp(), notifications: NotificationCenter())
        guardian.enter()
        guardian.cancel()
        XCTAssertEqual(window.alphaValue, 1)
    }

    func testTransitionStartShowsTheWindow() {
        let window = makeWindow()
        let guardian = CabinetFullScreenGuard(window: window, app: FakeApp(), notifications: NotificationCenter())
        guardian.enter()
        guardian.windowWillEnterFullScreen()
        XCTAssertEqual(window.alphaValue, 1)
        guardian.cancel()
    }

    func testSecondFailureGivesUp() {
        let window = makeWindow()
        let app = FakeApp()
        let guardian = CabinetFullScreenGuard(window: window, app: app, notifications: NotificationCenter())
        var gaveUp = 0
        guardian.onGiveUp = { gaveUp += 1 }
        guardian.enter()
        guardian.windowDidFailToEnterFullScreen()
        XCTAssertEqual(gaveUp, 0, "first failure retries")
        XCTAssertEqual(app.activations, 1, "the retry activates the app first")
        guardian.windowDidFailToEnterFullScreen()
        XCTAssertEqual(gaveUp, 1)
        XCTAssertEqual(window.alphaValue, 1)
    }
}
