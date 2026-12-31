import Foundation
import os
import PlayerControl

/// Shakes the gamepads connected to the TV. From any thread.
public protocol PadShaking: Sendable {
    /// - Parameters:
    ///   - slot: the TV's, counted from 1.
    ///   - strength: from 0 to 1; lasts until the next call.
    func shake(_ slot: Int, strength: Double)
}

/// Something the TV is told at once, not only with the next heartbeat.
public protocol StreamTelling: Sendable {
    func tell(_ request: StreamRequest)
}

/// How strongly each of the TV's pads is to shake. All of them are told every
/// time, so that the next packet makes up for a lost one; the TV lets them
/// rest when it hears nothing more.
public final class PadShakes: StreamRequesting {
    /// By slot; nil until the first shake, as most games have none.
    private let strengths = OSAllocatedUnfairLock<[UInt8]?>(initialState: nil)

    public init() {}

    public var requests: [StreamRequest] {
        strengths.withLock { $0 }.map { [StreamRequest(kind: .padShakes, payload: Data($0))] } ?? []
    }

    /// True if that is new.
    func set(_ strength: Double, slot: Int) -> Bool {
        guard PadReport.slots.contains(slot) else { return false }
        let level = UInt8((min(max(strength, 0), 1) * 255).rounded())
        return strengths.withLock { strengths in
            var all = strengths ?? [UInt8](repeating: 0, count: PadReport.slots.count)
            guard all[slot - 1] != level else { return false }
            all[slot - 1] = level
            strengths = all
            return true
        }
    }
}

/// Sends every change to the TV.
public final class StreamPadShaker: PadShaking {
    private let shakes: PadShakes
    private let tv: StreamTelling

    /// - Parameter shakes: what the heartbeat repeats.
    public init(shakes: PadShakes, tv: StreamTelling) {
        self.shakes = shakes
        self.tv = tv
    }

    public func shake(_ slot: Int, strength: Double) {
        if shakes.set(strength, slot: slot) { shakes.requests.forEach(tv.tell) }
    }
}

/// The motors of one of the TV's pads, which can only shake.
struct StreamedPadMotor: ForceOutput {
    let slot: Int
    let shaker: PadShaking

    func apply(_ forces: WheelForces) { shaker.shake(slot, strength: forces.shaking) }
}
