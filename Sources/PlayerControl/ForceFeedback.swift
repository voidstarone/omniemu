/// How strongly wheels and pads pass on what the game's own steering wheel
/// does. Raw values are kept in the user's settings.
public enum ForceFeedback: String, CaseIterable, Codable, Sendable {
    case off, gentle, medium, strong

    /// Of what the device can do.
    public var share: Double {
        switch self {
        case .off: 0
        case .gentle: 0.25
        case .medium: 0.5
        case .strong: 1
        }
    }
}
