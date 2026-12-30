/// Pads that are at rest while they play elsewhere.
@MainActor
final class RoutedGamepadSource: GamepadSource {
    private let source: GamepadSource
    private let isWanted: () -> Bool

    init(_ source: GamepadSource, isWanted: @escaping () -> Bool) {
        self.source = source
        self.isWanted = isWanted
    }

    var dpad: (x: Int, y: Int) { isWanted() ? source.dpad : (0, 0) }
    func start() { source.start() }
    func stop() { source.stop() }

    func pollButtonPresses() -> Set<Int> {
        // Asked in any case, so that old presses do not come later.
        let presses = source.pollButtonPresses()
        return isWanted() ? presses : []
    }
}
