import Foundation
import LibretroPlayerLib
import os
import QuartzCore

enum StreamEvent: Sendable {
    /// The TV shows the game, or does so again.
    case tvIsThere
    /// It has not said anything for a while.
    case tvIsGone
    case needsKeyFrame
    /// The menu on the TV opened or closed.
    case paused(Bool)
    /// The user left the game on the TV.
    case quit
}

/// Carries the game to the TV.
protocol StreamSending: AnyObject, Sendable {
    /// False while the TV is not there or cannot keep up. Otherwise one of
    /// `send(_:)` and `releaseFrame()` has to follow.
    func reserveFrame() -> Bool
    func releaseFrame()
    func send(_ frame: EncodedFrame)
    /// Interleaved stereo at 48 kHz.
    func send(sound samples: [Int16])
    /// Sound the TV has not played yet, in milliseconds; nil before it told.
    var waitingSound: Int? { get }
    /// The guns plugged into the TV, by slot, with every button that was held
    /// since the last time, however short.
    func takeGuns() -> [Int: StreamedGun]
}

/// Sends plain UDP: what is late is of no use, so nothing is sent again.
/// Not encrypted yet, so only for a network at home.
final class StreamConnectionImpl: StreamSending, TVCameraReaching, @unchecked Sendable {
    enum SetupError: LocalizedError {
        case noSocket(Int32)

        var errorDescription: String? {
            switch self {
            case .noSocket(let code): "cannot reach the TV: \(String(cString: strerror(code)))"
            }
        }
    }

    private struct HeardGun {
        var now: StreamedGun
        /// With what was held since the player last looked.
        var sinceTaken: StreamedGun
        var number: UInt32
        var heard: Double
    }

    private struct State {
        var isTVThere = false
        var isPaused = false
        var framesUnderWay = 0
        var lastHeard = 0.0
        var lastKeyRequest = 0.0
        var drawnAt: [UInt32: Double] = [:]
        var guns: [Int: HeardGun] = [:]
        var hasCamera = false
        var wantsCamera = false
        var cameraImage: Data?
        var log = StreamLog()
    }

    /// The TV's network port has 100 Mbit/s; faster bursts only fill the
    /// router's memory, until it drops some.
    private static let wireBitsPerSecond = 90_000_000.0
    private static let packetOverhead = 66
    /// Being drawn, encoded or sent.
    static let mostFramesUnderWay = 3
    private static let goneAfter = 2.0
    /// The TV repeats itself every 50 ms, so a trigger is let go when it stops.
    private static let gunGoneAfter = 0.4
    private static let keyFrameInterval = 0.15
    private static let answeredEvery: UInt32 = 15

    let events: AsyncStream<StreamEvent>
    private let onEvent: AsyncStream<StreamEvent>.Continuation
    private let session = UInt32.random(in: 1 ... .max)
    private let descriptor: Int32
    private let hello: Data
    private let cameraWanted: Data
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let videoQueue = DispatchQueue(label: "OmniEmuPlayer.stream.video", qos: .userInteractive)
    private let soundQueue = DispatchQueue(label: "OmniEmuPlayer.stream.sound", qos: .userInteractive)
    private let answerQueue = DispatchQueue(label: "OmniEmuPlayer.stream.answers", qos: .userInteractive)
    private let answers: DispatchSourceRead
    private let heartbeat: DispatchSourceTimer
    /// Belong to `videoQueue`.
    private var frameNumber: UInt32 = 0
    private var wireIsFreeAt = 0.0
    /// Belongs to `answerQueue`.
    private var cameraImages = CameraImageAssembler()

    private let clock: @Sendable () -> Double

    init(to destination: StreamDestination, size: CGSize, clock: @escaping @Sendable () -> Double) throws {
        self.clock = clock
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { throw SetupError.noSocket(errno) }
        var service = NET_SERVICE_TYPE_VI
        setsockopt(descriptor, SOL_SOCKET, SO_NET_SERVICE_TYPE, &service, socklen_t(MemoryLayout.size(ofValue: service)))
        var buffer: Int32 = 1 << 20
        setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &buffer, socklen_t(MemoryLayout.size(ofValue: buffer)))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = StreamPacket.port.bigEndian
        inet_pton(AF_INET, destination.address, &address.sin_addr)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else {
            let code = errno
            close(descriptor)
            throw SetupError.noSocket(code)
        }
        self.descriptor = descriptor
        hello = StreamPacket.hello(width: Int(size.width), height: Int(size.height), session: session).data
        cameraWanted = StreamPacket(session: session, kind: .cameraWanted).data
        (events, onEvent) = AsyncStream.makeStream()
        answers = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: answerQueue)
        heartbeat = DispatchSource.makeTimerSource(queue: answerQueue)
    }

    deinit {
        // Dispatch does not let go of a source that never ran.
        if !isStarted {
            answers.activate()
            heartbeat.activate()
        }
        answers.cancel()
        heartbeat.cancel()
        close(descriptor)
    }

    private var isStarted = false

    /// Looks for the TV from now on.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        answers.setEventHandler { [weak self] in self?.readAnswer() }
        heartbeat.setEventHandler { [weak self] in self?.beat() }
        heartbeat.schedule(deadline: .now(), repeating: 0.25)
        answers.activate()
        heartbeat.activate()
    }

    /// Tells the TV that the game is over.
    func end() {
        let bye = StreamPacket(session: session, kind: .bye).data
        // One may get lost.
        for _ in 0 ..< 3 { write(bye) }
        onEvent.finish()
    }

    // MARK: - To the TV

    func reserveFrame() -> Bool {
        state.withLock { state in
            guard state.isTVThere, state.framesUnderWay < Self.mostFramesUnderWay else {
                if state.isTVThere { state.log.skipped += 1 }
                return false
            }
            state.framesUnderWay += 1
            return true
        }
    }

    func releaseFrame() { state.withLock { $0.framesUnderWay -= 1 } }

    func send(_ frame: EncodedFrame) {
        let encodedAt = clock()
        videoQueue.async { [self] in
            frameNumber &+= 1
            let number = frameNumber
            if number % Self.answeredEvery == 0 { state.withLock { $0.drawnAt[number] = frame.drawnAt } }
            for packet in StreamPacket.video(frame.data, number: number, isKeyFrame: frame.isKeyFrame, session: session) {
                waitForWire(bytes: packet.payload.count + Self.packetOverhead)
                write(packet.data)
            }
            let sentAt = clock()
            state.withLock { state in
                state.framesUnderWay -= 1
                state.log.add(frame, encodedAt: encodedAt, sentAt: sentAt)
            }
        }
    }

    func send(sound samples: [Int16]) {
        soundQueue.async { [self] in
            guard state.withLock({ $0.isTVThere }) else { return }
            let bytes = samples.reduce(into: Data(capacity: samples.count * 2)) { data, sample in
                withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
            }
            for start in stride(from: 0, to: bytes.count, by: StreamPacket.mostPayload) {
                let part = bytes[start ..< min(start + StreamPacket.mostPayload, bytes.count)]
                write(StreamPacket(session: session, kind: .sound, payload: part).data)
            }
        }
    }

    var waitingSound: Int? { state.withLock { $0.log.last?.waitingSoundMilliseconds } }

    func takeGuns() -> [Int: StreamedGun] {
        let now = clock()
        return state.withLock { state in
            state.guns = state.guns.filter { now - $0.value.heard < Self.gunGoneAfter }
            defer { state.guns = state.guns.mapValues { HeardGun(now: $0.now, sinceTaken: $0.now, number: $0.number, heard: $0.heard) } }
            return state.guns.mapValues(\.sinceTaken)
        }
    }

    // MARK: - The TV's camera

    var hasCamera: Bool { state.withLock { $0.isTVThere && $0.hasCamera } }

    func setWantsCamera(_ wants: Bool) {
        state.withLock { $0.wantsCamera = wants }
        // The TV hears it again with every heartbeat.
        if wants { write(cameraWanted) }
    }

    func takeCameraImage() -> Data? {
        state.withLock { state in
            defer { state.cameraImage = nil }
            return state.cameraImage
        }
    }

    private func waitForWire(bytes: Int) {
        let now = clock()
        // Shorter waits are left to add up, as sleeping is not that exact.
        if wireIsFreeAt - now > 0.0003 { usleep(UInt32((wireIsFreeAt - now) * 1_000_000)) }
        wireIsFreeAt = max(wireIsFreeAt, now) + Double(bytes * 8) / Self.wireBitsPerSecond
    }

    private func write(_ data: Data) {
        let sent = data.withUnsafeBytes { Darwin.send(descriptor, $0.baseAddress, $0.count, 0) }
        if sent < 0 {
            let code = errno
            state.withLock { $0.log.note(error: code) }
        }
    }

    // MARK: - From the TV

    private func beat() {
        write(hello)
        let now = clock()
        let (isLost, wantsCamera, line) = state.withLock { state in
            let isLost = state.isTVThere && now - state.lastHeard > Self.goneAfter
            if isLost { state.isTVThere = false }
            return (isLost, state.wantsCamera, state.log.line(at: now))
        }
        if wantsCamera { write(cameraWanted) }
        if isLost { onEvent.yield(.tvIsGone) }
        if let line { NSLog("OmniEmuPlayer: stream: %@", line) }
    }

    private func readAnswer() {
        var bytes = [UInt8](repeating: 0, count: 2048)
        let count = recv(descriptor, &bytes, bytes.count, 0)
        guard count > 0, let packet = StreamPacket(Data(bytes[..<count])), packet.session == session else { return }
        if packet.kind == .quit {
            onEvent.yield(.quit)
            return
        }
        if packet.kind == .camera {
            if let image = cameraImages.add(packet) { state.withLock { $0.cameraImage = $0.wantsCamera ? image : nil } }
            return
        }
        let now = clock()
        if let gun = StreamedGun(packet) {
            state.withLock { state in
                // One packet may overtake another.
                if let last = state.guns[gun.slot], Int32(bitPattern: packet.number &- last.number) <= 0,
                   now - last.heard < Self.gunGoneAfter { return }
                let held = state.guns[gun.slot].map { gun.holding(buttonsOf: $0.sinceTaken) } ?? gun
                state.guns[gun.slot] = HeardGun(now: gun, sinceTaken: held, number: packet.number, heard: now)
                state.log.gunReports += 1
            }
            return
        }
        guard let status = StreamStatus(packet) else { return }
        let (isNew, wantsKeyFrame, changesPause) = state.withLock { state in
            defer {
                state.isTVThere = true
                state.lastHeard = now
                state.isPaused = status.isPaused
            }
            state.log.last = status
            state.hasCamera = status.hasCamera
            if let drawnAt = state.drawnAt.removeValue(forKey: status.frame) { state.log.answered.append(now - drawnAt) }
            // Those that never got an answer.
            if state.drawnAt.count > 20 { state.drawnAt.removeAll() }
            let wantsKeyFrame = status.needsKeyFrame && now - state.lastKeyRequest > Self.keyFrameInterval
            if wantsKeyFrame { state.lastKeyRequest = now }
            return (!state.isTVThere, wantsKeyFrame, state.isPaused != status.isPaused)
        }
        if changesPause { onEvent.yield(.paused(status.isPaused)) }
        if isNew { onEvent.yield(.tvIsThere) }
        if wantsKeyFrame { onEvent.yield(.needsKeyFrame) }
    }
}

/// What the stream did in the last seconds, for the log.
struct StreamLog: Sendable {
    private static let interval = 5.0

    var skipped = 0
    var gunReports = 0
    /// Seconds from drawing a frame until the TV's answer to it was here.
    var answered: [Double] = []
    var last: StreamStatus?
    private var encoding: [Double] = []
    private var sending: [Double] = []
    private var bytes = 0
    private var keyFrames = 0
    private var errors: [Int32: Int] = [:]
    private var since: Double?

    mutating func add(_ frame: EncodedFrame, encodedAt: Double, sentAt: Double) {
        encoding.append(encodedAt - frame.drawnAt)
        sending.append(sentAt - encodedAt)
        bytes += frame.data.count
        if frame.isKeyFrame { keyFrames += 1 }
    }

    mutating func note(error: Int32) { errors[error, default: 0] += 1 }

    /// Nil until it is time for another one, which starts afresh.
    mutating func line(at now: Double) -> String? {
        guard let since else {
            self.since = now
            return nil
        }
        guard now - since >= Self.interval else { return nil }
        defer {
            let last = last
            self = StreamLog(since: now)
            self.last = last
        }
        let failures = errors.map { "\($0.value)x \(String(cString: strerror($0.key)))" }.joined(separator: ", ")
        return "\(encoding.count) frames, \(keyFrames) key, \(skipped) skipped, "
            + String(format: "%.1f Mbit/s", Double(bytes * 8) / (now - since) / 1_000_000)
            + ", draw+encode \(Self.summary(encoding)), send \(Self.summary(sending)), to TV and back \(Self.summary(answered))"
            + (last.map {
                ", TV got \($0.delivered), lost \($0.lost), waiting \($0.waitingFrames.map(String.init) ?? "?")"
                    + " frames and \($0.waitingSoundMilliseconds) ms of sound"
            } ?? ", no TV")
            + (gunReports > 0 ? ", \(gunReports) gun reports" : "")
            + (failures.isEmpty ? "" : ", errors: \(failures)")
    }

    init(since: Double? = nil) { self.since = since }

    private static func summary(_ values: [Double]) -> String {
        let sorted = values.sorted()
        guard let last = sorted.last else { return "-" }
        return String(format: "%.1f/%.1f/%.1f ms", sorted[sorted.count / 2] * 1000, sorted[sorted.count * 95 / 100] * 1000, last * 1000)
    }
}
