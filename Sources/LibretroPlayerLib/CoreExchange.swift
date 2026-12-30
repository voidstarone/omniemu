import os

/// What the player and the core hand each other while a game runs. Dolphin
/// reads the controllers and delivers sound on threads of its own, at any
/// moment, so all of it sits behind locks.
final class CoreExchange: Sendable {
    struct Controllers: Sendable {
        var joypads: [JoypadState] = []
        var analogs: [AnalogState] = []
        var guns: [GunState] = []
        /// The keyboard and mouse of a computer.
        var computer = ComputerInput()
        /// Nil for a console without a touch screen.
        var touch: TouchState?
        /// The core asked for the sticks.
        var usesAnalog = false
    }

    /// Half a second of the usual 48 kHz stereo; a core that floods the
    /// player while nobody listens must not fill the memory.
    private static let maximumSamples = 48_000

    private let controllers = OSAllocatedUnfairLock(initialState: Controllers())
    private let sound = OSAllocatedUnfairLock(initialState: [Int16]())

    func withControllers<Result: Sendable>(_ body: @Sendable (inout Controllers) -> Result) -> Result {
        controllers.withLock(body)
    }

    func append(_ samples: UnsafeBufferPointer<Int16>) {
        sound.withLockUnchecked { sound in
            sound.append(contentsOf: samples)
            if sound.count > Self.maximumSamples { sound.removeFirst(sound.count - Self.maximumSamples) }
        }
    }

    /// Everything delivered since the last call.
    func takeSound() -> [Int16] {
        sound.withLock { sound in
            defer { sound = [] }
            return sound
        }
    }
}
