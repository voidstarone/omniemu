import Foundation
import PlayerControl

/// Takes what the pads connected to TVs do, when somebody wants to know.
@MainActor
protocol TVPadLending: AnyObject {
    /// Whether the TV app is to tell.
    var isWanted: Bool { get }
    /// All pads of one TV. It repeats itself about twice a second.
    /// - Parameter key: tells the TVs apart.
    func take(_ reports: [PadReport], from key: String)
}

/// The pads connected to TVs. They are known only while someone listens.
@MainActor
protocol TVPadReading: AnyObject, Sendable {
    var pads: [PadReport] { get }
    /// - Parameter listener: hears of every change until `stopListening`.
    func listen(as listener: AnyObject, onChange: @escaping () -> Void)
    func stopListening(as listener: AnyObject)
}

@MainActor
final class TVLentPadsImpl: TVPadLending, TVPadReading {
    /// Without a word for so long, the TV app is gone.
    static let goneAfter = Duration.seconds(2)

    private struct Lender {
        var reports: [PadReport]
        /// Counts what it told.
        var turn: Int
    }

    private let sleep: @MainActor (Duration) async -> Void
    private var listeners: [ObjectIdentifier: () -> Void] = [:]
    private var lenders: [String: Lender] = [:]

    init(sleep: @escaping @MainActor (Duration) async -> Void) { self.sleep = sleep }

    var isWanted: Bool { !listeners.isEmpty }
    var pads: [PadReport] { lenders.sorted { $0.key < $1.key }.flatMap(\.value.reports) }

    func listen(as listener: AnyObject, onChange: @escaping () -> Void) {
        listeners[ObjectIdentifier(listener)] = onChange
    }

    func stopListening(as listener: AnyObject) {
        listeners[ObjectIdentifier(listener)] = nil
        if !isWanted { lenders = [:] }
    }

    func take(_ reports: [PadReport], from key: String) {
        guard isWanted else { return }
        let old = lenders[key], turn = (old?.turn ?? 0) + 1
        lenders[key] = Lender(reports: reports, turn: turn)
        if old?.reports != reports { tell() }
        Task { [weak self, sleep] in
            await sleep(Self.goneAfter)
            self?.forget(key, ifStillAt: turn)
        }
    }

    private func forget(_ key: String, ifStillAt turn: Int) {
        guard lenders[key]?.turn == turn else { return }
        lenders[key] = nil
        tell()
    }

    private func tell() { listeners.values.forEach { $0() } }
}

/// Reads the TV's pads for a screen that sets controls.
@MainActor
final class TVPadPressMonitorImpl: PadPressMonitor {
    var onChange: ((PadState) -> Void)?
    private let tv: TVPadReading

    init(tv: TVPadReading) { self.tv = tv }

    func start() { tv.listen(as: self) { [weak self] in self?.tell() } }
    func stop() { tv.stopListening(as: self) }

    private func tell() {
        onChange?(PadState(pressed: tv.pads.reduce(into: [:]) { $0[$1.family, default: []].formUnion($1.controls) }))
    }
}

/// Notices the TV's pads coming and going.
@MainActor
final class TVPadConnectionObserverImpl: JoystickConnectionObserver {
    var onChange: (() -> Void)?
    private let tv: TVPadReading
    private var known: Set<PadFamily> = []

    init(tv: TVPadReading) { self.tv = tv }

    func start() { tv.listen(as: self) { [weak self] in self?.look() } }

    func stop() {
        tv.stopListening(as: self)
        known = []
    }

    private func look() {
        let present = Set(tv.pads.map(\.family))
        guard present != known else { return }
        known = present
        onChange?()
    }
}

extension PadReport {
    var family: PadFamily { PadFamily(rawValue: kind) ?? .standard }

    var controls: Set<PadControl> {
        Set((0 ..< UInt16.bitWidth).filter { buttons & 1 << $0 != 0 }.compactMap { family.control(numbered: $0) })
            .union(PadControl.pushed(left: left, right: right, leftTrigger: leftTrigger, rightTrigger: rightTrigger))
    }
}
