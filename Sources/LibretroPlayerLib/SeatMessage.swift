import Foundation
import PlayerControl

/// What the player at the left tells the one at the right, a line each. The
/// right one runs only when told to, so the two boards stay in step, also
/// while the game is paused or its process frozen.
public enum SeatMessage: Equatable, Sendable {
    /// Run this many frames, this much faster than the game's own rate.
    case run(frames: Int, speed: Double)
    case command(PlayerCommand)
    /// Keep a state under this date.
    case keepState(Date)
    /// By the state's file name.
    case loadState(String)
    case deleteState(String)
    case volume(Float)
    case filter(PictureFilter)
    /// The guns and pads plugged into the TV, for the next frame.
    case tvInput(StreamedInput)
    /// Passed on from OmniEmu: the window's size and the mouse's aim.
    case host(HostMessage)

    var line: String {
        switch self {
        case .run(let frames, let speed): "run \(frames) \(speed)"
        case .command(let command): "command \(command.rawValue)"
        case .keepState(let date): "keep \(date.timeIntervalSinceReferenceDate)"
        case .loadState(let name): "load \(name)"
        case .deleteState(let name): "delete \(name)"
        case .volume(let volume): "volume \(volume)"
        case .filter(let filter): "filter \(filter.rawValue)"
        case .tvInput(let input): "tv " + input.text
        case .host(let message): "host " + String(decoding: MessageLine.data(message).dropLast(), as: UTF8.self)
        }
    }

    init?(line: String) {
        let words = line.split(separator: " ", maxSplits: 1).map(String.init)
        guard words.count == 2 else { return nil }
        let value = words[1]
        let message: SeatMessage? = switch words[0] {
        case "run": Self.run(value)
        case "command": PlayerCommand(rawValue: value).map(Self.command)
        case "keep": Double(value).map { .keepState(Date(timeIntervalSinceReferenceDate: $0)) }
        case "load": .loadState(value)
        case "delete": .deleteState(value)
        case "volume": Float(value).map(Self.volume)
        case "filter": PictureFilter(rawValue: value).map(Self.filter)
        case "tv": .tvInput(StreamedInput(text: value))
        case "host": MessageLine.message(in: Data(value.utf8)).map(Self.host)
        default: nil
        }
        guard let message else { return nil }
        self = message
    }

    private static func run(_ value: String) -> SeatMessage? {
        let numbers = value.split(separator: " ")
        guard numbers.count == 2, let frames = Int(numbers[0]), let speed = Double(numbers[1]) else { return nil }
        return .run(frames: frames, speed: speed)
    }

    /// For a pipe.
    public var data: Data { Data((line + "\n").utf8) }
}

/// Puts messages together from what arrives in pieces.
public struct SeatMessageReader: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func read(_ data: Data) -> [SeatMessage] {
        pending.append(data)
        guard let end = pending.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = pending[..<end]
        pending = Data(pending[pending.index(after: end)...])
        return complete.split(separator: UInt8(ascii: "\n")).compactMap {
            SeatMessage(line: String(decoding: $0, as: UTF8.self))
        }
    }
}

public extension [SeatMessage] {
    /// Frames that wait together are run together and shown once.
    func joiningRuns() -> [SeatMessage] {
        reduce(into: []) { joined, message in
            if case .run(let more, let speed) = message, case .run(let frames, _) = joined.last {
                joined[joined.count - 1] = .run(frames: frames + more, speed: speed)
            } else if case .run(let more, let speed) = message, case .tvInput(let input) = joined.last,
                      case .run(let frames, _) = joined.dropLast().last {
                joined.replaceSubrange(joined.count - 2 ..< joined.count, with: [.tvInput(input), .run(frames: frames + more, speed: speed)])
            } else {
                joined.append(message)
            }
        }
    }
}

/// "gun:0201ff… pad:0103…", or "none".
extension StreamedInput {
    private static let gun = "gun", pad = "pad"

    var text: String {
        let parts = guns.map { (Self.gun, $0.bytes) } + pads.map { (Self.pad, $0.bytes) }
        guard !parts.isEmpty else { return "none" }
        return parts.map { name, bytes in name + ":" + bytes.map { String(format: "%02x", $0) }.joined() }.joined(separator: " ")
    }

    init(text: String) {
        self.init()
        for part in text.split(separator: " ") {
            let halves = part.split(separator: ":")
            guard halves.count == 2, let bytes = Self.bytes(halves[1]) else { continue }
            switch String(halves[0]) {
            case Self.gun: StreamedGun(bytes: bytes).map { guns.append($0) }
            case Self.pad: StreamedPad(bytes: bytes).map { pads.append($0) }
            default: break
            }
        }
    }

    private static func bytes(_ text: Substring) -> [UInt8]? {
        let digits = Array(text)
        guard digits.count.isMultiple(of: 2) else { return nil }
        let bytes = stride(from: 0, to: digits.count, by: 2).compactMap { UInt8(String(digits[$0 ... $0 + 1]), radix: 16) }
        return bytes.count == digits.count / 2 ? bytes : nil
    }
}
