import HIDAccess
import XCTest
import IOKit.hid
@testable import OmniEmu

final class GamepadElementClassifierTests: XCTestCase {
    private func desktop(_ usage: Int, cookie: UInt32, min: Int = 0, max: Int = 1) -> HIDElementDescription {
        HIDElementDescription(usagePage: UInt32(kHIDPage_GenericDesktop), usage: UInt32(usage),
                              cookie: cookie, logicalMin: min, logicalMax: max)
    }

    private func button(_ number: UInt32, cookie: UInt32) -> HIDElementDescription {
        HIDElementDescription(usagePage: UInt32(kHIDPage_Button), usage: number, cookie: cookie, logicalMin: 0, logicalMax: 1)
    }

    func testPadWithHatAndButtons() {
        let layout = GamepadElementClassifier.layout(of: [
            desktop(kHIDUsage_GD_Hatswitch, cookie: 1, max: 7),
            button(1, cookie: 2),
            button(2, cookie: 3),
            desktop(kHIDUsage_GD_X, cookie: 4, min: -127, max: 127),
        ])
        XCTAssertEqual(layout.hatIndex, 0)
        XCTAssertEqual(layout.buttonIndices, [1: 1, 2: 2])
        XCTAssertFalse(layout.hasAbsolutePointerAxes)
        XCTAssertTrue(layout.isGamepad)
        XCTAssertEqual(Set(layout.routedElementIndices), [0, 1, 2])
    }

    func testFirstHatWins() {
        let layout = GamepadElementClassifier.layout(of: [
            desktop(kHIDUsage_GD_Hatswitch, cookie: 1, max: 7),
            desktop(kHIDUsage_GD_Hatswitch, cookie: 2, max: 7),
        ])
        XCTAssertEqual(layout.hatIndex, 0)
        XCTAssertEqual(layout.routedElementIndices, [0])
    }

    func testDpadUsagesAreCollectedLastWins() {
        let layout = GamepadElementClassifier.layout(of: [
            desktop(kHIDUsage_GD_DPadUp, cookie: 1),
            desktop(kHIDUsage_GD_DPadDown, cookie: 2),
            desktop(kHIDUsage_GD_DPadUp, cookie: 3),
        ])
        XCTAssertEqual(layout.dpadIndices, [kHIDUsage_GD_DPadUp: 2, kHIDUsage_GD_DPadDown: 1])
        XCTAssertTrue(layout.isGamepad)
    }

    /// Light guns without hat or d-pad are not gamepads.
    func testButtonsOnlyIsNotAGamepad() {
        let layout = GamepadElementClassifier.layout(of: [button(1, cookie: 1), button(2, cookie: 2)])
        XCTAssertFalse(layout.isGamepad)
    }

    /// Only buttons 1...16 are face buttons.
    func testButtonRange() {
        let layout = GamepadElementClassifier.layout(of: [
            desktop(kHIDUsage_GD_Hatswitch, cookie: 1, max: 7),
            button(0, cookie: 2),
            button(16, cookie: 3),
            button(17, cookie: 4),
        ])
        XCTAssertEqual(layout.buttonIndices, [16: 2])
    }

    /// A gun handle with absolute axes keeps its trigger for the cursor
    /// tracker, regardless of descriptor order.
    func testCursorDeviceTriggerIsNotAButton() {
        let layout = GamepadElementClassifier.layout(of: [
            button(1, cookie: 1),
            button(2, cookie: 2),
            desktop(kHIDUsage_GD_Hatswitch, cookie: 3, max: 7),
            desktop(kHIDUsage_GD_X, cookie: 4, min: 0, max: 4095),
        ])
        XCTAssertTrue(layout.hasAbsolutePointerAxes)
        XCTAssertEqual(layout.buttonIndices, [2: 1])
    }

    /// Absolute axes are never routed, only flagged.
    func testAxesAreNotRouted() {
        let layout = GamepadElementClassifier.layout(of: [
            desktop(kHIDUsage_GD_DPadLeft, cookie: 1),
            desktop(kHIDUsage_GD_Y, cookie: 2, min: 0, max: 4095),
        ])
        XCTAssertEqual(layout.routedElementIndices, [0])
    }

    func testCursorDevicesAreSharedOthersSeized() {
        var cursor = GamepadElementLayout()
        cursor.hasAbsolutePointerAxes = true
        XCTAssertFalse(GamepadElementClassifier.shouldSeize(cursor, primaryUsage: kHIDUsage_GD_Mouse))
        XCTAssertFalse(GamepadElementClassifier.shouldSeize(cursor, primaryUsage: kHIDUsage_GD_Pointer))
        // Absolute axes on a joystick interface: still seized.
        XCTAssertTrue(GamepadElementClassifier.shouldSeize(cursor, primaryUsage: kHIDUsage_GD_Joystick))
        XCTAssertTrue(GamepadElementClassifier.shouldSeize(GamepadElementLayout(), primaryUsage: kHIDUsage_GD_Mouse))
    }
}
