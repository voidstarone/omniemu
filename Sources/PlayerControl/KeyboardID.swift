/// One of the Mac's keyboards. macOS joins them all into one for apps, so this
/// is what the hardware says of itself.
public enum KeyboardID: Codable, Hashable, Sendable {
    /// The Mac's own.
    case builtIn
    case external(HardwareUnit)
}

extension KeyboardID: Rediscoverable {
    public var unit: HardwareUnit? {
        if case .external(let unit) = self { unit } else { nil }
    }
}

/// Written as "builtin" or as the hardware is.
extension KeyboardID {
    private static let builtInText = "builtin"

    public var text: String { unit?.text ?? Self.builtInText }

    public init?(text: String) {
        if text == Self.builtInText {
            self = .builtIn
        } else if let unit = HardwareUnit(text: text) {
            self = .external(unit)
        } else {
            return nil
        }
    }
}
