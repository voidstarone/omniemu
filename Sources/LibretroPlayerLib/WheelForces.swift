import Foundation

/// What the motors in an arcade cabinet's steering wheel or in a console's
/// controller do.
public struct WheelForces: Equatable, Sendable {
    /// How strongly the wheel is drawn to the middle, and slowed down; from 0
    /// to 1.
    public var centring: Double
    public var damping: Double
    /// A lasting push and a short jolt, from -1 to 1, right being positive.
    public var push: Double
    public var jolt: Double
    /// From 0 to 1, for what is held in the hands. It has no direction, so
    /// that a real wheel leaves it alone instead of turning to one side.
    public var shake: Double

    /// What it comes to for motors that can only shake.
    public var shaking: Double { max(abs(jolt), shake) }

    public static let none = WheelForces()

    public init(centring: Double = 0, damping: Double = 0, push: Double = 0, jolt: Double = 0, shake: Double = 0) {
        self.centring = Self.fit(centring, 0 ... 1)
        self.damping = Self.fit(damping, 0 ... 1)
        self.push = Self.fit(push, -1 ... 1)
        self.jolt = Self.fit(jolt, -1 ... 1)
        self.shake = Self.fit(shake, 0 ... 1)
    }

    /// Motors must never get what is not a number.
    private static func fit(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 0
    }

    public func scaled(by share: Double) -> WheelForces {
        WheelForces(
            centring: centring * share, damping: damping * share, push: push * share, jolt: jolt * share, shake: shake * share
        )
    }
}

/// Something with a motor.
public protocol ForceOutput: Sendable {
    /// Lasts until the next call.
    func apply(_ forces: WheelForces)
}

/// Passes forces on, and ends them unless they are renewed: a game that is
/// paused, hangs or loses its player must not leave a motor pulling.
public final class ExpiringForces: @unchecked Sendable {
    private let output: ForceOutput
    private let lifetime: DispatchTimeInterval
    /// Devices take their time, which the game does not have. Guards all below
    /// but `next`.
    private let queue = DispatchQueue(label: "wheel forces", qos: .userInteractive)
    private var expiry: DispatchWorkItem?
    private var applied = WheelForces.none

    private let lock = NSLock()
    /// The newest, while the device is busy with those before.
    private var next: WheelForces?

    public init(output: ForceOutput, lifetime: DispatchTimeInterval = .milliseconds(250)) {
        self.output = output
        self.lifetime = lifetime
    }

    /// To be called every frame.
    public func feel(_ forces: WheelForces) {
        let isWaiting = lock.withLock {
            defer { next = forces }
            return next != nil
        }
        if !isWaiting { queue.async { self.applyNext() } }
    }

    /// Returns once the motor rests.
    public func stop() {
        lock.withLock { next = nil }
        queue.sync {
            expiry?.cancel()
            apply(.none)
        }
    }

    private func applyNext() {
        let taken = lock.withLock {
            defer { next = nil }
            return next
        }
        guard let taken else { return }
        expiry?.cancel()
        apply(taken)
        guard taken != .none else { return }
        let expiry = DispatchWorkItem { [weak self] in self?.apply(.none) }
        self.expiry = expiry
        queue.asyncAfter(deadline: .now() + lifetime, execute: expiry)
    }

    private func apply(_ forces: WheelForces) {
        guard forces != applied else { return }
        applied = forces
        output.apply(forces)
    }
}

/// The commands of Logitech's wheels without TrueForce, as Linux's
/// hid-lg4ff.c has them. The wheel itself centres and slows down, so that a
/// force too late or the wrong way round cannot make it swing.
public struct LogitechForceCommands: Sendable {
    public static let length = 7
    private enum Slot { static let push: UInt8 = 0x10, damping: UInt8 = 0x20 }
    private enum Order { static let start: UInt8 = 0x01, stop: UInt8 = 0x03 }

    /// What the wheel was told last.
    private var centring: [[UInt8]] = [Self.command([0xF5])]
    private var damping = Self.command([Slot.damping | Order.stop])
    private var push = Self.command([Slot.push | Order.stop])

    public init() {}

    /// What to send for the wheel to do this; nothing if it does already.
    public mutating func commands(for forces: WheelForces) -> [[UInt8]] {
        let centring = Self.centring(forces.centring), damping = Self.damping(forces.damping)
        let push = Self.push(min(max(forces.push + forces.jolt, -1), 1))
        var commands: [[UInt8]] = []
        // The push first: it is what must not go on for too long.
        if push != self.push { commands.append(push) }
        if damping != self.damping { commands.append(damping) }
        if centring != self.centring { commands += centring }
        (self.centring, self.damping, self.push) = (centring, damping, push)
        return commands
    }

    private static func command(_ bytes: [UInt8]) -> [UInt8] {
        bytes + [UInt8](repeating: 0, count: length - bytes.count)
    }

    private static func centring(_ strength: Double) -> [[UInt8]] {
        let magnitude = Int(strength * 0xFFFF), knee = 0xAAAA
        guard magnitude > 0 else { return [command([0xF5])] }
        let below = min(magnitude, knee), above = magnitude - below
        let slope = UInt8((0x0C * below + 0x06 * above) / 2 / knee)
        let limit = UInt8(min((0x80 * below + 0xFF * above) / knee, 0xFF))
        return [command([0xFE, 0x0D, slope, slope, limit]), command([0x14])]
    }

    private static func damping(_ strength: Double) -> [UInt8] {
        let level = UInt8((strength * 15).rounded())
        return command(level == 0 ? [Slot.damping | Order.stop] : [Slot.damping | Order.start, 0x0C, level, 0, level, 0, 0xFF])
    }

    /// 0x80 is no force, and more pulls to the left.
    private static func push(_ force: Double) -> [UInt8] {
        let level = UInt8(0x80 - Int((force * 0x7F).rounded()))
        return command(level == 0x80 ? [Slot.push | Order.stop] : [Slot.push | Order.start, 0x08, level, 0x80])
    }
}
