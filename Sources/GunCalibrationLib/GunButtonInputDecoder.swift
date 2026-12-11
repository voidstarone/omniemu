import Foundation

/// One button-like press on a gun, decoded from a raw HID input value.
public enum GunButtonInput: Equatable, Sendable {
    /// Keyboard page (0x07) key; `usage` is the HID keyboard usage.
    case key(usage: UInt32)
    /// Button page (0x09) button; `number` is the 1-based button usage.
    case button(number: UInt32)
    /// Hat switch direction, 0...7 = north, then clockwise.
    case hat(position: UInt32)
}

/// Turns raw HID input values into button presses. One decoder shared by
/// the rebind capture and the gun-buttons probe, so the two can never
/// disagree about what counts as a press.
public enum GunButtonInputDecoder {
    /// The guns carry a phantom element whose usage reads 0xFFFFFFFF; it
    /// fires around every key press and names nothing.
    public static let phantomUsage: UInt32 = 0xFFFF_FFFF

    /// Hat positions that are a direction. Any other hat value (8, 15,
    /// -1: the device's null state) is the neutral position.
    public static let hatPositions = 0...7

    private static let keyboardPage: UInt32 = 0x07
    private static let buttonPage: UInt32 = 0x09
    private static let genericDesktopPage: UInt32 = 0x01
    private static let hatSwitchUsage: UInt32 = 0x39

    /// The press an input value represents, or nil for releases, the
    /// neutral hat position, phantom elements and everything that is not
    /// a key, button or hat (aim axes).
    ///
    /// What "released" means depends on the usage page: keys and buttons
    /// are released at value 0, but a hat reports its direction as the
    /// value, so 0 is a press (north) and only out-of-range values are
    /// neutral.
    public static func decodePress(usagePage: UInt32, usage: UInt32, value: Int) -> GunButtonInput? {
        guard usage != phantomUsage else { return nil }
        switch usagePage {
        case keyboardPage:
            return value != 0 ? .key(usage: usage) : nil
        case buttonPage:
            return value != 0 ? .button(number: usage) : nil
        case genericDesktopPage where usage == hatSwitchUsage:
            return hatPositions.contains(value) ? .hat(position: UInt32(value)) : nil
        default:
            return nil
        }
    }
}
