/// The setup assistant's screens, in the order they are shown.
enum SetupStep: Int, CaseIterable {
    case intro, welcome, emulators, lightGuns, ready

    /// The first later screen that is shown.
    func next(where isShown: (SetupStep) -> Bool) -> SetupStep? {
        Self.allCases.first { $0.rawValue > rawValue && isShown($0) }
    }

    /// Nil on the first screen with something to read: the intro plays once.
    func previous(where isShown: (SetupStep) -> Bool) -> SetupStep? {
        Self.allCases.last { $0.rawValue < rawValue && $0 != .intro && isShown($0) }
    }
}
