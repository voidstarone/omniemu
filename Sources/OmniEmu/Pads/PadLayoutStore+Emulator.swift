/// What the players' choices come to in one emulator.
extension PadLayoutStore {
    /// The console controller a player has.
    func controllerKey(for scope: PadLayoutScope, player: Int, emulator: PadEmulator) -> String {
        emulator.takesOtherControllers ? controllerKey(for: scope, player: player) : scope.consoleKey
    }

    /// The device a player uses. Where the keyboard always works, the first
    /// player has it until somebody chooses otherwise; elsewhere a player who
    /// chose it keeps their gamepad.
    func pad(forPlayer player: Int, playing controllerKey: String, emulator: PadEmulator) -> PadReference? {
        let chosen = pad(forPlayer: player, playing: controllerKey)
        guard emulator.readsKeyboard else { return chosen?.isKeyboard == true ? pad(forPlayer: player) : chosen }
        let isKeyboardFree = !(1...emulator.playerCount).contains {
            pad(forPlayer: $0, playing: controllerKey).map { $0.isKeyboard && $0.keyboardID == nil } == true
        }
        return chosen ?? (player == 1 && isKeyboardFree ? .keyboard : nil)
    }
}
