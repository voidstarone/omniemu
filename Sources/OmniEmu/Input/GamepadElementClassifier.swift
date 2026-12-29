import Foundation
import IOKit.hid
import GunCalibrationLib

/// Which elements of a HID device drive gamepad navigation, as indices
/// into the element list the layout was classified from.
struct GamepadElementLayout: Equatable, Sendable {
    /// First Generic Desktop hat switch.
    var hatIndex: Int?
    /// Generic Desktop d-pad usages (0x90...0x93), keyed by usage; a later
    /// element with the same usage wins.
    var dpadIndices: [Int: Int] = [:]
    /// Button page usages 1...16, keyed by usage number; a later element
    /// with the same usage wins.
    var buttonIndices: [Int: Int] = [:]
    /// True when the device carries absolute pointer axes, marking it as a
    /// cursor device the cursor tracker follows.
    var hasAbsolutePointerAxes = false

    /// Only devices with a d-pad or hat switch are gamepads; this keeps
    /// light guns (buttons only) out of gamepad handling.
    var isGamepad: Bool { hatIndex != nil || !dpadIndices.isEmpty }

    /// Indices of every element whose values the source routes.
    var routedElementIndices: [Int] {
        [hatIndex].compactMap { $0 } + Array(dpadIndices.values) + Array(buttonIndices.values)
    }
}

/// Decides from a device's element descriptions which elements are its
/// hat, d-pad and face buttons. Pure: it sees plain
/// `HIDElementDescription` values, never an `IOHIDElement`.
enum GamepadElementClassifier {
    static let dpadUsages: ClosedRange<Int> = kHIDUsage_GD_DPadUp...kHIDUsage_GD_DPadLeft
    static let buttonUsages: ClosedRange<Int> = 1...16

    static func layout(of elements: [HIDElementDescription]) -> GamepadElementLayout {
        var layout = GamepadElementLayout()
        var buttonCandidates: [(usage: Int, index: Int)] = []
        for (index, element) in elements.enumerated() {
            let usagePage = Int(element.usagePage)
            let usage = Int(element.usage)
            if usagePage == kHIDPage_GenericDesktop, usage == kHIDUsage_GD_Hatswitch, layout.hatIndex == nil {
                layout.hatIndex = index
            } else if usagePage == kHIDPage_GenericDesktop, dpadUsages.contains(usage) {
                layout.dpadIndices[usage] = index
            } else if usagePage == kHIDPage_GenericDesktop, usage == kHIDUsage_GD_X || usage == kHIDUsage_GD_Y {
                if IOHIDDeviceInfo.isAbsolute(logicalMin: element.logicalMin, logicalMax: element.logicalMax) {
                    layout.hasAbsolutePointerAxes = true
                }
            } else if usagePage == kHIDPage_Button, buttonUsages.contains(usage) {
                buttonCandidates.append((usage, index))
            }
        }
        // The primary trigger of a cursor device fires through the cursor
        // tracker; counting it here would map one gun pull to both A
        // (launch selected) and the gun trigger (launch aimed-at game).
        // Decided after the axis scan so descriptor ordering cannot matter.
        for candidate in buttonCandidates where !(layout.hasAbsolutePointerAxes && candidate.usage == 1) {
            layout.buttonIndices[candidate.usage] = candidate.index
        }
        return layout
    }

    /// Sony pads in particular are claimed by Apple's Game Controller
    /// framework, so a plain open fails with kIOReturnExclusiveAccess;
    /// those are seized. Cursor devices (absolute-pointer guns whose
    /// primary usage is mouse or pointer) are opened shared instead,
    /// because the cursor tracker follows them for aiming and a seize
    /// would starve its input stream.
    static func shouldSeize(_ layout: GamepadElementLayout, primaryUsage: Int) -> Bool {
        let cursorDevice = layout.hasAbsolutePointerAxes
            && (primaryUsage == kHIDUsage_GD_Pointer || primaryUsage == kHIDUsage_GD_Mouse)
        return !cursorDevice
    }
}
