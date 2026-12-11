import Foundation
import IOKit.hid

/// What a HID usage means to the cursor pipeline. Names the usage numbers
/// once, so element parsing and value routing cannot disagree.
enum PointerInputKind: Equatable, Sendable {
    enum Axis: Equatable, Hashable, Sendable {
        case x
        case y
    }

    /// Generic Desktop X or Y.
    case axis(Axis)
    /// Button page, numbers 1...32: the ones that fit the cursor's button
    /// bitmask. Number 1 is the trigger.
    case button(number: UInt32)
    /// Button page outside 1...32: registered with the device but never
    /// part of the bitmask.
    case otherButton
    /// Keyboard page: carries the gun's player switch.
    case keyboard
    case other

    /// Button numbers the bitmask can hold.
    static let maskedButtons: ClosedRange<UInt32> = 1...32
    /// The primary button, the only one that arms a trigger.
    static let triggerButton: UInt32 = 1

    init(usagePage: UInt32, usage: UInt32) {
        switch Int(usagePage) {
        case kHIDPage_GenericDesktop:
            switch Int(usage) {
            case kHIDUsage_GD_X: self = .axis(.x)
            case kHIDUsage_GD_Y: self = .axis(.y)
            default: self = .other
            }
        case kHIDPage_Button:
            self = Self.maskedButtons.contains(usage) ? .button(number: usage) : .otherButton
        case kHIDPage_KeyboardOrKeypad:
            self = .keyboard
        default:
            self = .other
        }
    }
}
