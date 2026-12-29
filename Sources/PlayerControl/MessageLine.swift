import Foundation

/// Messages between OmniEmu and its player: one JSON object per line.
public enum MessageLine {
    public static func data(_ message: some Encodable) -> Data {
        // JSON escapes line breaks, so there are none within a message.
        guard let json = try? JSONEncoder().encode(message) else { return Data() }
        return json + [UInt8(ascii: "\n")]
    }

    public static func message<Message: Decodable>(in line: Data) -> Message? {
        try? JSONDecoder().decode(Message.self, from: line)
    }
}

/// Puts messages together from what arrives in pieces. Lines that are no
/// message are skipped.
public struct MessageLineReader<Message: Decodable & Sendable>: Sendable {
    private var pending = Data()

    public init() {}

    public mutating func read(_ data: Data) -> [Message] {
        pending.append(data)
        guard let end = pending.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
        let complete = pending[..<end]
        pending = Data(pending[pending.index(after: end)...])
        return complete.split(separator: UInt8(ascii: "\n")).compactMap { MessageLine.message(in: Data($0)) }
    }
}

extension FileHandle {
    /// What arrives through a pipe, until its other end closes.
    public var arrivals: AsyncStream<Data> {
        AsyncStream { continuation in
            readabilityHandler = { input in
                let data = input.availableData
                if data.isEmpty {
                    input.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
        }
    }
}

/// The writing end of a pipe to a process that may be gone or stuck, which
/// must not stop this one.
public struct MessagePipe: Sendable {
    private let handle: FileHandle

    public init(_ handle: FileHandle) {
        self.handle = handle
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(handle.fileDescriptor, F_SETFL, O_NONBLOCK)
    }

    /// Short lines are taken whole or, once the pipe is full, not at all.
    public func write(_ data: Data) {
        _ = data.withUnsafeBytes { Foundation.write(handle.fileDescriptor, $0.baseAddress, $0.count) }
    }

    public func close() { try? handle.close() }
}
