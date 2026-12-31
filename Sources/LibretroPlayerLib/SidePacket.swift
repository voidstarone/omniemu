import Foundation

/// What the right board of a linked game hands to the left one when both are
/// played on a TV, which gets one picture and one sound from them.
public enum SidePacket: Equatable, Sendable {
    /// A finished picture, by the number of its shared surface.
    case picture(UInt32)
    /// As its core made it, interleaved stereo.
    case sound([Int16])
    /// How many it took so far.
    case coins(Int)
    /// How strongly one of the TV's gamepads is to shake, from 0 to 1.
    case shake(slot: Int, strength: Double)

    private static let head = 5
    /// Far more than a frame has of anything.
    private static let mostPayload = 1 << 20

    /// The kind, how long the rest is, and the rest, little endian.
    public var data: Data {
        let (kind, payload): (UInt8, Data) = switch self {
        case .picture(let id): (1, Self.bytes(of: [id.littleEndian]))
        case .coins(let coins): (3, Self.bytes(of: [UInt32(clamping: coins).littleEndian]))
        case .shake(let slot, let strength):
            (4, Data([UInt8(clamping: slot), UInt8((min(max(strength, 0), 1) * 255).rounded())]))
        case .sound(let samples): (2, Self.bytes(of: samples.map(\.littleEndian)))
        }
        return Data([kind]) + Self.bytes(of: [UInt32(payload.count).littleEndian]) + payload
    }

    private static func bytes(of values: [some FixedWidthInteger]) -> Data {
        values.withUnsafeBytes { Data($0) }
    }

    private static func number(in payload: Data) -> UInt32 { payload.reversed().reduce(0) { $0 << 8 | UInt32($1) } }

    private init?(kind: UInt8, payload: Data) {
        switch kind {
        case 1 where payload.count == 4:
            self = .picture(Self.number(in: payload))
        case 3 where payload.count == 4:
            self = .coins(Int(Self.number(in: payload)))
        case 4 where payload.count == 2:
            self = .shake(slot: Int(payload[payload.startIndex]), strength: Double(payload[payload.startIndex + 1]) / 255)
        case 2 where payload.count.isMultiple(of: 2):
            self = .sound(payload.withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: 2).map {
                    Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self))
                }
            })
        default: return nil
        }
    }

    /// Puts packets together from what arrives in pieces.
    public struct Reader: Sendable {
        private var pending = Data()

        public init() {}

        public mutating func read(_ data: Data) -> [SidePacket] {
            pending.append(data)
            var packets: [SidePacket] = []
            var position = 0
            pending.withUnsafeBytes { bytes in
                while bytes.count - position >= SidePacket.head {
                    let size = Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: position + 1, as: UInt32.self)))
                    let start = position + SidePacket.head
                    guard size <= SidePacket.mostPayload else {
                        // Not from the other board; nothing after it can be told apart.
                        position = bytes.count
                        return
                    }
                    guard bytes.count - start >= size else { return }
                    if let packet = SidePacket(kind: bytes[position], payload: Data(bytes[start ..< start + size])) {
                        packets.append(packet)
                    }
                    position = start + size
                }
            }
            pending = Data(pending.dropFirst(position))
            return packets
        }
    }
}
