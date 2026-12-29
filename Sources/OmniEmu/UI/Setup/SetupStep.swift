/// The setup assistant's screens, in the order they are shown.
enum SetupStep: Int, CaseIterable {
    case intro, welcome, emulators, lightGuns, ready

    var next: SetupStep? { SetupStep(rawValue: rawValue + 1) }

    /// Nil on the first screen with something to read: the intro plays once.
    var previous: SetupStep? {
        self == .intro || self == .welcome ? nil : SetupStep(rawValue: rawValue - 1)
    }
}
