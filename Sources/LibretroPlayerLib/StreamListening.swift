import Clocks
import Foundation
import os

/// Takes one kind of thing the TV sends out of the stream. The connection
/// knows nothing of guns, pads or cameras, so a new kind of device is a new
/// listener. Called from the stream's own thread.
public protocol StreamListening: Sendable {
    var kinds: Set<StreamPacket.Kind> { get }
    func take(_ packet: StreamPacket)
}

/// Something the TV is to do.
public struct StreamRequest: Equatable, Sendable {
    public let kind: StreamPacket.Kind
    public let payload: Data

    public init(kind: StreamPacket.Kind, payload: Data = Data()) {
        self.kind = kind
        self.payload = payload
    }
}

/// Wants something of the TV, which hears it again with every heartbeat.
public protocol StreamRequesting: Sendable {
    var requests: [StreamRequest] { get }
}

/// What a device plugged into the TV does. It comes whole every time, so
/// that the next packet makes up for a lost one.
public protocol StreamedReport: Equatable, Sendable {
    static var kind: StreamPacket.Kind { get }
    /// Counted from 1; tells devices of one kind apart.
    var slot: Int { get }
    init?(_ packet: StreamPacket)
    /// The same with the buttons held that `other` holds.
    func holding(buttonsOf other: Self) -> Self
    /// The same with nothing held.
    var released: Self { get }
}

/// The latest reports of one kind of device, with every button that was held
/// since the last look, however short.
public final class StreamedReports<Report: StreamedReport>: StreamListening {
    private struct Heard {
        var now: Report
        /// With what was held since somebody last looked.
        var sinceTaken: Report
        var number: UInt32
        var at: TimeInterval
    }

    public let kinds: Set<StreamPacket.Kind> = [Report.kind]
    private let clock: UptimeClock
    private let silence: TimeInterval
    private let absence: TimeInterval
    private let heard = OSAllocatedUnfairLock(initialState: [Int: Heard]())

    /// - Parameters:
    ///   - silence: how long until buttons are let go. The TV repeats itself
    ///     every 50 ms.
    ///   - absence: how long until the device counts as unplugged.
    public init(clock: UptimeClock, silence: TimeInterval = 0.4, absence: TimeInterval) {
        self.clock = clock
        self.silence = silence
        self.absence = absence
    }

    public func take(_ packet: StreamPacket) {
        guard let report = Report(packet) else { return }
        let now = clock.now
        heard.withLock { [silence] heard in
            let last = heard[report.slot]
            // One packet may overtake another.
            if let last, Int32(bitPattern: packet.number &- last.number) <= 0, now - last.at < silence { return }
            heard[report.slot] = Heard(
                now: report, sinceTaken: last.map { report.holding(buttonsOf: $0.sinceTaken) } ?? report,
                number: packet.number, at: now
            )
        }
    }

    /// By slot.
    public func take() -> [Report] {
        let now = clock.now
        return heard.withLock { [silence, absence] heard in
            heard = heard.filter { now - $0.value.at < absence }
            let reports = heard.values.sorted { $0.now.slot < $1.now.slot }.map {
                now - $0.at < silence ? $0.sinceTaken : $0.now.released
            }
            for (slot, last) in heard { heard[slot]?.sinceTaken = now - last.at < silence ? last.now : last.now.released }
            return reports
        }
    }
}

/// The TV's camera, out of the stream.
public final class StreamedCamera: TVCameraReaching, StreamListening, StreamRequesting {
    private struct State {
        /// When the TV last said that it has one.
        var seenAt: TimeInterval?
        var isWanted = false
        var images = CameraImageAssembler()
        var image: Data?
    }

    /// The TV tells several times a second.
    private static let goneAfter: TimeInterval = 2

    public let kinds: Set<StreamPacket.Kind> = [.status, .camera]
    private let clock: UptimeClock
    private let state = OSAllocatedUnfairLock(initialState: State())

    public init(clock: UptimeClock) { self.clock = clock }

    public func take(_ packet: StreamPacket) {
        if let status = StreamStatus(packet) {
            let now = clock.now
            state.withLock { $0.seenAt = status.hasCamera ? now : nil }
        } else {
            state.withLock { state in
                if let image = state.images.add(packet) { state.image = state.isWanted ? image : nil }
            }
        }
    }

    public var requests: [StreamRequest] { state.withLock { $0.isWanted ? [StreamRequest(kind: .cameraWanted)] : [] } }

    public var hasCamera: Bool {
        let now = clock.now
        return state.withLock { $0.seenAt.map { now - $0 < Self.goneAfter } ?? false }
    }

    public func setWantsCamera(_ wants: Bool) { state.withLock { $0.isWanted = wants } }

    public func takeCameraImage() -> Data? {
        state.withLock { state in
            defer { state.image = nil }
            return state.image
        }
    }
}
