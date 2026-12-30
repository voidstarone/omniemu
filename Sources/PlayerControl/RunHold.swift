/// What the speedrun timer can wait for.
public enum RunHold: String, Codable, CaseIterable, Sendable {
    /// The user paused the emulation, or a menu is open.
    case emulatorPause
    /// The game shows its own pause screen, as far as can be told.
    case gamePause
    case loading
    case film

    /// As it always was, until the user chooses.
    public static let usual: Set<RunHold> = [.emulatorPause]
}
