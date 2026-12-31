import HIDAccess
import XCTest
import IOKit.hid
@testable import OmniEmu

final class PointerDeviceClassifierTests: XCTestCase {
    private func axis(_ usage: Int, cookie: UInt32, min: Int, max: Int) -> HIDElementDescription {
        HIDElementDescription(usagePage: UInt32(kHIDPage_GenericDesktop), usage: UInt32(usage),
                              cookie: cookie, logicalMin: min, logicalMax: max)
    }

    private func button(_ number: UInt32, cookie: UInt32) -> HIDElementDescription {
        HIDElementDescription(usagePage: UInt32(kHIDPage_Button), usage: number, cookie: cookie, logicalMin: 0, logicalMax: 1)
    }

    private func key(_ usage: UInt32, cookie: UInt32) -> HIDElementDescription {
        HIDElementDescription(usagePage: UInt32(kHIDPage_KeyboardOrKeypad), usage: usage, cookie: cookie)
    }

    /// A RetroShooter-style absolute mouse: both axes absolute, buttons
    /// collected, tracked.
    func testAbsoluteGunIsTracked() {
        let elements = [
            button(1, cookie: 10),
            axis(kHIDUsage_GD_X, cookie: 11, min: 0, max: 4095),
            axis(kHIDUsage_GD_Y, cookie: 12, min: 0, max: 4095),
            button(2, cookie: 13),
            key(0x04, cookie: 14),
        ]
        let layout = PointerDeviceClassifier.layout(of: elements)
        XCTAssertEqual(layout.x, PointerDeviceLayout.Axis(elementIndex: 1, logicalMin: 0, logicalMax: 4095, isAbsolute: true))
        XCTAssertEqual(layout.y, PointerDeviceLayout.Axis(elementIndex: 2, logicalMin: 0, logicalMax: 4095, isAbsolute: true))
        XCTAssertEqual(layout.buttonIndices, [0, 3])
        XCTAssertEqual(layout.tracking, .tracked)
    }

    /// Keyboard elements are never routed: they carry the player switch
    /// and are classified outside the registered set.
    func testRoutedElementsAreButtonsThenAxes() {
        let elements = [
            button(1, cookie: 10),
            axis(kHIDUsage_GD_X, cookie: 11, min: 0, max: 4095),
            axis(kHIDUsage_GD_Y, cookie: 12, min: 0, max: 4095),
            key(0x04, cookie: 14),
        ]
        let layout = PointerDeviceClassifier.layout(of: elements)
        XCTAssertEqual(layout.routedElementIndices, [0, 1, 2])
    }

    /// A plain mouse reports deltas (negative minimum): followed through
    /// the system cursor, not tracked.
    func testRelativeMouseIsRelativeOnly() {
        let layout = PointerDeviceClassifier.layout(of: [
            axis(kHIDUsage_GD_X, cookie: 1, min: -127, max: 127),
            axis(kHIDUsage_GD_Y, cookie: 2, min: -127, max: 127),
            button(1, cookie: 3),
        ])
        XCTAssertEqual(layout.x?.isAbsolute, false)
        XCTAssertEqual(layout.y?.isAbsolute, false)
        XCTAssertEqual(layout.tracking, .relativeOnly)
    }

    /// A non-negative but small range is not absolute: the range must
    /// exceed `HIDElementDescription.absoluteRangeThreshold`.
    func testSmallNonNegativeRangeIsRelative() {
        let layout = PointerDeviceClassifier.layout(of: [
            axis(kHIDUsage_GD_X, cookie: 1, min: 0, max: 255),
            axis(kHIDUsage_GD_Y, cookie: 2, min: 0, max: 255),
        ])
        XCTAssertEqual(layout.tracking, .relativeOnly)
    }

    func testKeyboardIsNotAPointer() {
        let layout = PointerDeviceClassifier.layout(of: [key(0x04, cookie: 1), key(0x05, cookie: 2)])
        XCTAssertNil(layout.x)
        XCTAssertNil(layout.y)
        XCTAssertEqual(layout.tracking, .notAPointer)
    }

    /// A second collection's X/Y never replaces the first.
    func testFirstAxisElementWins() {
        let layout = PointerDeviceClassifier.layout(of: [
            axis(kHIDUsage_GD_X, cookie: 1, min: 0, max: 4095),
            axis(kHIDUsage_GD_X, cookie: 2, min: -127, max: 127),
            axis(kHIDUsage_GD_Y, cookie: 3, min: 0, max: 4095),
            axis(kHIDUsage_GD_Y, cookie: 4, min: -127, max: 127),
        ])
        XCTAssertEqual(layout.x?.elementIndex, 0)
        XCTAssertEqual(layout.y?.elementIndex, 2)
        XCTAssertEqual(layout.routedElementIndices, [0, 2])
    }

    /// Every Button-page element is registered, including numbers the
    /// button mask cannot hold.
    func testEveryButtonPageElementIsCollected() {
        let layout = PointerDeviceClassifier.layout(of: [
            button(0, cookie: 1),
            button(33, cookie: 2),
            axis(kHIDUsage_GD_X, cookie: 3, min: 0, max: 4095),
        ])
        XCTAssertEqual(layout.buttonIndices, [0, 1])
    }

    /// A missing axis counts as absolute, so a lone relative axis is still
    /// tracked; pinned so a refactor does not change it silently.
    func testLoneRelativeAxisIsTracked() {
        let layout = PointerDeviceClassifier.layout(of: [axis(kHIDUsage_GD_X, cookie: 1, min: -127, max: 127)])
        XCTAssertEqual(layout.tracking, .tracked)
    }

    /// Other Generic Desktop usages (wheel, Z, hat) are not pointer axes.
    func testOtherGenericDesktopUsagesAreIgnored() {
        let layout = PointerDeviceClassifier.layout(of: [
            axis(kHIDUsage_GD_Wheel, cookie: 1, min: -127, max: 127),
            axis(kHIDUsage_GD_Hatswitch, cookie: 2, min: 0, max: 7),
        ])
        XCTAssertEqual(layout.tracking, .notAPointer)
        XCTAssertEqual(layout.routedElementIndices, [])
    }
}

final class PointerInputKindTests: XCTestCase {
    func testGenericDesktopAxes() {
        XCTAssertEqual(PointerInputKind(usagePage: 0x01, usage: 0x30), .axis(.x))
        XCTAssertEqual(PointerInputKind(usagePage: 0x01, usage: 0x31), .axis(.y))
        XCTAssertEqual(PointerInputKind(usagePage: 0x01, usage: 0x39), .other)
    }

    func testButtonsInsideTheMask() {
        XCTAssertEqual(PointerInputKind(usagePage: 0x09, usage: 1), .button(number: 1))
        XCTAssertEqual(PointerInputKind(usagePage: 0x09, usage: 32), .button(number: 32))
    }

    func testButtonsOutsideTheMask() {
        XCTAssertEqual(PointerInputKind(usagePage: 0x09, usage: 0), .otherButton)
        XCTAssertEqual(PointerInputKind(usagePage: 0x09, usage: 33), .otherButton)
    }

    func testKeyboardAndOtherPages() {
        XCTAssertEqual(PointerInputKind(usagePage: 0x07, usage: 0x04), .keyboard)
        XCTAssertEqual(PointerInputKind(usagePage: 0x0C, usage: 0xE9), .other)
    }

    func testTriggerIsButtonOne() {
        XCTAssertEqual(PointerInputKind.triggerButton, 1)
    }
}
