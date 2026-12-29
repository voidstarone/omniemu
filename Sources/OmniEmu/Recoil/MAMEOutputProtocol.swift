import Foundation
import Network

/// Events produced by MAME's `-output network` server.
enum MAMEOutputEvent: Equatable, Sendable {
    /// "mame_start = <game>" — a game session began.
    case gameStart(String)
    /// "mame_stop = <game>" — the game session ended.
    case gameStop(String)
    /// "<name> = <value>" — one output changed (digital outputs are 0/1).
    case output(name: String, value: Int)
}

/// Line parser for the MAME network output protocol. Lines are separated by
/// CR and/or LF and have the form "name = value".
enum MAMEOutputParser {
    /// Maximum bytes kept for one line. A peer streaming without line
    /// terminators must not grow the buffer without bound.
    static let maxLineLength = 4096
    /// First byte of a line that was dropped for exceeding `maxLineLength`;
    /// the rest of that line is skipped when its terminator finally arrives.
    private static let discardedLineMarker: UInt8 = 0

    /// Appends `chunk` to `buffer` and returns all complete events found.
    static func parse(accumulating buffer: inout Data, chunk: Data) -> [MAMEOutputEvent] {
        buffer.append(chunk)
        var events: [MAMEOutputEvent] = []
        var start = buffer.startIndex
        var index = start
        while index < buffer.endIndex {
            let byte = buffer[index]
            if byte == 0x0A || byte == 0x0D {
                if index > start, buffer[start] != discardedLineMarker,
                   let line = String(data: buffer[start..<index], encoding: .utf8),
                   let event = parseLine(line) {
                    events.append(event)
                }
                start = buffer.index(after: index)
                index = start
            } else {
                index = buffer.index(after: index)
            }
        }
        buffer.removeSubrange(buffer.startIndex..<start)
        // An unterminated line over the cap is dropped. Keep only the marker
        // so the remainder of the line is ignored, and log once per overlong
        // line rather than once per received chunk.
        if buffer.count > maxLineLength {
            let alreadyDiscarding = buffer.first == discardedLineMarker
            buffer = Data([discardedLineMarker])
            if !alreadyDiscarding {
                NSLog("MAME output: dropping unterminated line longer than %d bytes", maxLineLength)
            }
        }
        return events
    }

    /// Parses one "name = value" line into an event, or nil if not parseable.
    static func parseLine(_ rawLine: String) -> MAMEOutputEvent? {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, let equals = line.firstIndex(of: "=") else { return nil }
        let name = line[..<equals].trimmingCharacters(in: .whitespaces)
        let valueText = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        if name == "mame_start" { return .gameStart(valueText) }
        if name == "mame_stop" { return .gameStop(valueText) }
        // Digital outputs are integers; tolerate floats from analog outputs.
        // Garbage and non-finite/out-of-range numbers are ignored: converting
        // them would trap (Int(nan), Int(inf), overflowing Int(Double)).
        let value: Int
        if let integer = Int(valueText) {
            value = integer
        } else if let number = Double(valueText), number.isFinite,
                  let rounded = Int(exactly: number.rounded()) {
            value = rounded
        } else {
            return nil
        }
        return .output(name: name, value: value)
    }
}

/// A live connection to MAME's output network server. Abstracted so the
/// service's socket lifecycle and reconnect behavior can be faked in tests.
protocol MAMEOutputSession: AnyObject {
    /// Called on the session's internal queue with every parsed event.
    var onEvent: ((MAMEOutputEvent) -> Void)? { get set }
    func start(host: String, port: UInt16)
    func stop()
}

/// Connects to MAME's network output server and reconnects while the app
/// runs. Events are delivered on an internal serial queue.
final class MAMEOutputSessionImpl: MAMEOutputSession, @unchecked Sendable {
    private let queue = DispatchQueue(label: "omniemu.recoil.output")
    private var connection: NWConnection?
    private var buffer = Data()
    private var host = "127.0.0.1"
    private var port: UInt16 = 8000
    private var stopped = true
    private var reconnecting = false

    /// Called on the client's internal queue with every parsed event.
    var onEvent: ((MAMEOutputEvent) -> Void)?

    func start(host: String, port: UInt16) {
        queue.async { [self] in
            self.host = host
            self.port = port
            self.stopped = false
            self.connect()
        }
    }

    func stop() {
        queue.async { [self] in
            self.stopped = true
            self.connection?.cancel()
            self.connection = nil
            self.buffer.removeAll(keepingCapacity: true)
        }
    }

    private func connect() {
        guard !stopped, connection == nil else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            self.queue.async { self.stateChanged(state, connection: connection) }
        }
        connection.start(queue: queue)
    }

    private func stateChanged(_ state: NWConnection.State, connection: NWConnection) {
        guard !stopped else { return }
        switch state {
        case .ready:
            buffer.removeAll(keepingCapacity: true)
            receive(connection: connection)
        case .failed, .cancelled:
            if self.connection === connection {
                self.connection = nil
                scheduleReconnect()
            }
        default:
            break
        }
    }

    private func receive(connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                guard !self.stopped, self.connection === connection else { return }
                if let data, !data.isEmpty {
                    let events = MAMEOutputParser.parse(accumulating: &self.buffer, chunk: data)
                    for event in events {
                        self.onEvent?(event)
                    }
                }
                if error != nil || isComplete {
                    if self.connection === connection {
                        self.connection = nil
                    }
                    self.scheduleReconnect()
                } else {
                    self.receive(connection: connection)
                }
            }
        }
    }

    private func scheduleReconnect() {
        guard !stopped, !reconnecting else { return }
        reconnecting = true
        queue.asyncAfter(deadline: .now() + .seconds(1)) { [weak self] in
            guard let self else { return }
            self.reconnecting = false
            guard !self.stopped, self.connection == nil else { return }
            self.connect()
        }
    }
}
