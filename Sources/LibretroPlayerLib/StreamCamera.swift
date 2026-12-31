import CoreGraphics
import Foundation
import ImageIO

/// Puts the pictures of the TV's camera, which come as JPEG, back together.
/// Only the newest one matters.
public struct CameraImageAssembler: Sendable {
    /// Of 640 x 480 pixels, far more than one needs.
    private static let mostParts = 1000

    private var number: UInt32?
    private var parts: [Data?] = []
    private var missing = 0

    public init() {}

    /// Returns the picture once the last packet of it is here.
    public mutating func add(_ packet: StreamPacket) -> Data? {
        let count = Int(packet.parts), part = Int(packet.part)
        guard packet.kind == .camera, (1 ... Self.mostParts).contains(count), part < count, !packet.payload.isEmpty else { return nil }
        if let number, packet.number != number || count != parts.count {
            guard Int32(bitPattern: packet.number &- number) > 0 else { return nil }
            self.number = nil
        }
        if number == nil {
            number = packet.number
            parts = Array(repeating: nil, count: count)
            missing = count
        }
        guard parts[part] == nil else { return nil }
        parts[part] = packet.payload
        missing -= 1
        return missing == 0 ? parts.reduce(into: Data()) { $0.append($1 ?? Data()) } : nil
    }
}

extension CameraPicture {
    /// Nil when it is no picture.
    /// - Parameter jpeg: also as webcams send it, without the tables
    ///   everybody is supposed to know.
    public init?(jpeg: Data) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(JPEGTables.completing(jpeg) as CFData, options),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options), image.width <= 1920, image.height <= 1920 else { return nil }
        let bytesPerRow = image.width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard isDrawn, let picture = bytes.withUnsafeBytes({
            CameraPicture(croppingToFourByThree: $0, width: image.width, height: image.height, bytesPerRow: bytesPerRow)
        }) else { return nil }
        self = picture
    }
}

/// The Huffman tables of the JPEG standard (annex K.3), which Motion JPEG
/// leaves out.
enum JPEGTables {
    static func completing(_ jpeg: Data) -> Data {
        let bytes = [UInt8](jpeg)
        var at = 2
        while at + 4 <= bytes.count, bytes[at] == 0xFF {
            let marker = bytes[at + 1]
            if marker == 0xC4 { return jpeg }
            // The picture itself starts here.
            if marker == 0xDA { return Data(bytes[..<at] + segment + bytes[at...]) }
            at += 2 + Int(bytes[at + 2]) << 8 + Int(bytes[at + 3])
        }
        return jpeg
    }

    static let segment: [UInt8] = {
        let tables = table(0x00, dcBrightnessCounts, Array(0 ... 11)) + table(0x10, acBrightnessCounts, acBrightness)
            + table(0x01, dcColourCounts, Array(0 ... 11)) + table(0x11, acColourCounts, acColour)
        let length = tables.count + 2
        return [0xFF, 0xC4, UInt8(length >> 8), UInt8(length & 0xFF)] + tables
    }()

    private static func table(_ id: UInt8, _ counts: [UInt8], _ values: [UInt8]) -> [UInt8] { [id] + counts + values }

    private static let dcBrightnessCounts: [UInt8] = [0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0]
    private static let dcColourCounts: [UInt8] = [0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0]
    private static let acBrightnessCounts: [UInt8] = [0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7D]
    private static let acColourCounts: [UInt8] = [0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77]
    private static let acBrightness: [UInt8] = [
        0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71,
        0x14, 0x32, 0x81, 0x91, 0xA1, 0x08, 0x23, 0x42, 0xB1, 0xC1, 0x15, 0x52, 0xD1, 0xF0, 0x24, 0x33, 0x62, 0x72,
        0x82, 0x09, 0x0A, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x34, 0x35, 0x36, 0x37,
        0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59,
        0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x83,
        0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0xA2, 0xA3,
        0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA, 0xC2, 0xC3,
        0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA, 0xE1, 0xE2,
        0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF1, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA,
    ]
    private static let acColour: [UInt8] = [
        0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22,
        0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xA1, 0xB1, 0xC1, 0x09, 0x23, 0x33, 0x52, 0xF0, 0x15, 0x62, 0x72, 0xD1,
        0x0A, 0x16, 0x24, 0x34, 0xE1, 0x25, 0xF1, 0x17, 0x18, 0x19, 0x1A, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x35, 0x36,
        0x37, 0x38, 0x39, 0x3A, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4A, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
        0x59, 0x5A, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6A, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A,
        0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A,
        0xA2, 0xA3, 0xA4, 0xA5, 0xA6, 0xA7, 0xA8, 0xA9, 0xAA, 0xB2, 0xB3, 0xB4, 0xB5, 0xB6, 0xB7, 0xB8, 0xB9, 0xBA,
        0xC2, 0xC3, 0xC4, 0xC5, 0xC6, 0xC7, 0xC8, 0xC9, 0xCA, 0xD2, 0xD3, 0xD4, 0xD5, 0xD6, 0xD7, 0xD8, 0xD9, 0xDA,
        0xE2, 0xE3, 0xE4, 0xE5, 0xE6, 0xE7, 0xE8, 0xE9, 0xEA, 0xF2, 0xF3, 0xF4, 0xF5, 0xF6, 0xF7, 0xF8, 0xF9, 0xFA,
    ]
}

/// The TV's camera, as the stream reaches it.
public protocol TVCameraReaching: AnyObject, Sendable {
    /// One is plugged in, and the TV's user lets the app use it.
    var hasCamera: Bool { get }
    /// The TV runs it only while it is wanted.
    func setWantsCamera(_ wants: Bool)
    /// The latest picture as JPEG; nil when there is none since the last call.
    func takeCameraImage() -> Data?
}

/// Looks through the TV's camera.
public final class TVCamera: CameraLooking {
    private let tv: TVCameraReaching
    private let queue = DispatchQueue(label: "OmniEmuPlayer.stream.camera", qos: .userInitiated)
    private let latest = LatestPicture()

    public init(tv: TVCameraReaching) { self.tv = tv }

    public func start() {
        latest.open()
        tv.setWantsCamera(true)
    }

    public func stop() {
        tv.setWantsCamera(false)
        _ = tv.takeCameraImage()
        latest.close()
    }

    /// Unpacks beside the game, which gets the picture a frame later.
    public func takePicture() -> CameraPicture? {
        if let image = tv.takeCameraImage() {
            queue.async { [latest] in CameraPicture(jpeg: image).map(latest.put) }
        }
        return latest.take()
    }
}

/// The TV's camera while there is one, else the Mac's, also when that
/// changes during the game.
public final class NearestCamera: CameraLooking {
    private let tv: TVCameraReaching
    private let tvCamera: CameraLooking
    private let macCamera: CameraLooking
    private var used: CameraLooking?

    public init(tv: TVCameraReaching, tvCamera: CameraLooking, macCamera: CameraLooking) {
        self.tv = tv
        self.tvCamera = tvCamera
        self.macCamera = macCamera
    }

    public func start() { use(nearest) }

    public func stop() { use(nil) }

    public func takePicture() -> CameraPicture? {
        if used != nil { use(nearest) }
        return used?.takePicture()
    }

    private var nearest: CameraLooking { tv.hasCamera ? tvCamera : macCamera }

    private func use(_ camera: CameraLooking?) {
        guard camera !== used else { return }
        used?.stop()
        used = camera
        camera?.start()
    }
}
