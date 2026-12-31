import Foundation
import GunIdentity

/// The packets between the player and OmniEmu's app on the TV. All numbers
/// are little endian. `TVApp/src/packet.h` is the other end; change both
/// together.
public struct StreamPacket: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        /// `cameraWanted` is repeated while the game looks, and so is
        /// `padShakes`: a strength from 0 to 255 for each slot.
        case hello = 1, video, sound, bye, cameraWanted, padShakes
        case status = 16, quit, gun, camera, pad
    }

    public static let port: UInt16 = 48110
    public static let mostPayload = 1200
    static let headerSize = 20
    private static let magic: UInt32 = 0x314D_454F // "OEM1"

    public var session: UInt32
    public var kind: Kind
    public var isKeyFrame = false
    /// Of the frame.
    public var number: UInt32 = 0
    public var part: UInt16 = 0
    public var parts: UInt16 = 1
    public var payload = Data()

    public init(session: UInt32, kind: Kind, payload: Data = Data()) {
        self.session = session
        self.kind = kind
        self.payload = payload
    }

    public var data: Data {
        var data = Data(capacity: Self.headerSize + payload.count)
        data.append(littleEndian: Self.magic)
        data.append(littleEndian: session)
        data.append(kind.rawValue)
        data.append(isKeyFrame ? 1 : 0)
        data.append(littleEndian: UInt16(0))
        data.append(littleEndian: number)
        data.append(littleEndian: part)
        data.append(littleEndian: parts)
        data.append(payload)
        return data
    }

    public init?(_ data: Data) {
        guard data.count >= Self.headerSize, data.uint32(at: 0) == Self.magic,
              let kind = Kind(rawValue: data[data.startIndex + 8]) else { return nil }
        self.init(session: data.uint32(at: 4), kind: kind, payload: Data(data.dropFirst(Self.headerSize)))
        isKeyFrame = data[data.startIndex + 9] & 1 != 0
        number = data.uint32(at: 12)
        part = data.uint16(at: 16)
        parts = data.uint16(at: 18)
    }

    /// One frame, in packets a network takes whole.
    public static func video(_ frame: Data, number: UInt32, isKeyFrame: Bool, session: UInt32) -> [StreamPacket] {
        let parts = (frame.count + mostPayload - 1) / mostPayload
        guard parts > 0, let count = UInt16(exactly: parts) else { return [] }
        return (0 ..< count).map { part in
            let start = frame.startIndex + Int(part) * mostPayload
            var packet = StreamPacket(
                session: session, kind: .video, payload: frame[start ..< min(start + mostPayload, frame.endIndex)]
            )
            packet.isKeyFrame = isKeyFrame
            packet.number = number
            packet.part = part
            packet.parts = count
            return packet
        }
    }

    /// Says what is coming.
    public static func hello(width: Int, height: Int, session: UInt32) -> StreamPacket {
        var payload = Data()
        payload.append(littleEndian: UInt32(width))
        payload.append(littleEndian: UInt32(height))
        payload.append(littleEndian: UInt32(1)) // H.264
        return StreamPacket(session: session, kind: .hello, payload: payload)
    }
}

/// How the stream gets to the TV, as the TV tells.
public struct StreamStatus: Equatable, Sendable {
    /// The frame it answers.
    public let frame: UInt32
    public let delivered: UInt32
    public let lost: UInt32
    /// Frames the TV has not shown yet; nil when it does not know.
    public let waitingFrames: Int?
    public let waitingSoundMilliseconds: Int
    public let needsKeyFrame: Bool
    /// The user opened the menu on the TV.
    public let isPaused: Bool
    /// It has a camera the game may look through.
    public let hasCamera: Bool

    public init?(_ packet: StreamPacket) {
        let data = packet.payload
        guard packet.kind == .status, data.count >= 13 else { return nil }
        frame = packet.number
        delivered = data.uint32(at: 0)
        lost = data.uint32(at: 4)
        let waiting = Int(Int16(bitPattern: data.uint16(at: 8)))
        waitingFrames = waiting < 0 ? nil : waiting
        waitingSoundMilliseconds = Int(data.uint16(at: 10))
        needsKeyFrame = data[data.startIndex + 12] != 0
        isPaused = data.count > 13 && data[data.startIndex + 13] != 0
        hasCamera = data.count > 14 && data[data.startIndex + 14] != 0
    }
}

/// What a light gun plugged into the TV does.
public struct StreamedGun: StreamedReport {
    public static let kind = StreamPacket.Kind.gun
    /// Counted from 1.
    public let slot: Int
    /// As the OmniEmuGunHID driver's virtual stick gives it, see `GunState`.
    public private(set) var report: Data
    private static let buttons = 9 ... 10

    public init?(_ packet: StreamPacket) {
        guard packet.kind == Self.kind else { return nil }
        self.init(bytes: Array(packet.payload))
    }

    /// The slot, then the report.
    init?(bytes: [UInt8]) {
        guard bytes.count >= 12, VirtualGunIdentity.slots.contains(Int(bytes[0])) else { return nil }
        slot = Int(bytes[0])
        report = Data(bytes[1 ..< 12])
    }

    var bytes: [UInt8] { [UInt8(slot)] + report }

    /// The same with the buttons held that `other` holds.
    public func holding(buttonsOf other: StreamedGun) -> StreamedGun {
        var gun = self
        for byte in Self.buttons { gun.report[byte] |= other.report[byte] }
        return gun
    }

    public var released: StreamedGun {
        var gun = self
        for byte in Self.buttons { gun.report[byte] = 0 }
        return gun
    }
}

extension Data {
    mutating func append(littleEndian value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    fileprivate func uint16(at offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    fileprivate func uint32(at offset: Int) -> UInt32 {
        UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16
    }
}
