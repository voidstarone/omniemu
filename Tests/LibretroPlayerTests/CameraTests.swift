import CoreGraphics
import ImageIO
@testable import LibretroPlayerLib
import UniformTypeIdentifiers
import XCTest

final class CameraTests: XCTestCase {
    private func packet(_ number: UInt32, _ part: UInt16, of parts: UInt16, _ payload: [UInt8]) -> StreamPacket {
        var packet = StreamPacket(session: 1, kind: .camera, payload: Data(payload))
        packet.number = number
        packet.part = part
        packet.parts = parts
        return packet
    }

    func testOnlyTheNewestPictureOfTheTVIsPutTogether() {
        var images = CameraImageAssembler()
        XCTAssertNil(images.add(packet(1, 1, of: 2, [3])))
        XCTAssertNil(images.add(packet(1, 1, of: 2, [3])), "twice")
        XCTAssertEqual(images.add(packet(1, 0, of: 2, [1, 2])), Data([1, 2, 3]))
        XCTAssertNil(images.add(packet(2, 0, of: 2, [4])))
        XCTAssertEqual(images.add(packet(3, 0, of: 1, [5])), Data([5]))
        XCTAssertNil(images.add(packet(2, 1, of: 2, [4])), "too late")
        XCTAssertNil(images.add(packet(4, 0, of: 0, [4])))
        XCTAssertNil(images.add(packet(4, 2, of: 2, [4])))
    }

    func testAWidePictureLosesItsSides() throws {
        // Two bytes too many in every row, as cameras have them.
        let rows: [[UInt32]] = (0 ..< 3).map { row in (0 ..< 8).map { row * 10 + $0 } + [99] }
        let picture = try XCTUnwrap(rows.flatMap { $0 }.withUnsafeBytes {
            CameraPicture(croppingToFourByThree: $0, width: 8, height: 3, bytesPerRow: 36)
        })
        XCTAssertEqual(picture, CameraPicture(width: 4, height: 3, pixels: [2, 3, 4, 5, 12, 13, 14, 15, 22, 23, 24, 25]))
        XCTAssertNil([UInt32](repeating: 0, count: 3).withUnsafeBytes {
            CameraPicture(croppingToFourByThree: $0, width: 4, height: 1, bytesPerRow: 16)
        })
    }

    /// Webcams leave the Huffman tables out.
    func testAWebcamsPictureIsRead() throws {
        let size = 64
        let context = try XCTUnwrap(CGContext(
            data: nil, width: size, height: size * 3 / 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size / 2, height: size))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let jpeg = [UInt8](data as Data)
        var bare: [UInt8] = Array(jpeg.prefix(2)), tables: [UInt8] = [], at = 2
        while jpeg[at + 1] != 0xDA {
            let end = at + 2 + Int(jpeg[at + 2]) << 8 + Int(jpeg[at + 3])
            if jpeg[at + 1] == 0xC4 { tables += jpeg[(at + 4) ..< end] } else { bare += jpeg[at ..< end] }
            at = end
        }
        bare += jpeg[at...]
        try XCTSkipUnless(Set(tables) == Set(JPEGTables.segment.dropFirst(4)), "macOS made tables of its own")
        for image in [jpeg, bare] {
            let picture = try XCTUnwrap(CameraPicture(jpeg: Data(image)))
            XCTAssertEqual([picture.width, picture.height], [64, 48])
            XCTAssertGreaterThan(picture.pixels[0] >> 16 & 0xFF, 200)
            XCTAssertLessThan(picture.pixels[63] >> 16 & 0xFF, 50)
        }
        XCTAssertNil(CameraPicture(jpeg: Data([1, 2, 3])))
        XCTAssertNil(CameraPicture(jpeg: Data([0xFF, 0xD8, 0xFF, 0xE0, 0xFF])))
    }

    func testTheCameraOfTheTVComesFirstWhileThereIsOne() {
        final class TV: TVCameraReaching, @unchecked Sendable {
            var hasCamera = false
            func setWantsCamera(_ wants: Bool) {}
            func takeCameraImage() -> Data? { nil }
        }
        final class Camera: CameraLooking {
            var isOn = false
            func start() { isOn = true }
            func stop() { isOn = false }
            func takePicture() -> CameraPicture? { nil }
        }
        let tv = TV(), tvCamera = Camera(), macCamera = Camera()
        let nearest = NearestCamera(tv: tv, tvCamera: tvCamera, macCamera: macCamera)
        func running() -> [Bool] {
            _ = nearest.takePicture()
            return [tvCamera.isOn, macCamera.isOn]
        }
        XCTAssertEqual(running(), [false, false], "nobody looks")
        nearest.start()
        XCTAssertEqual(running(), [false, true])
        tv.hasCamera = true
        XCTAssertEqual(running(), [true, false])
        nearest.stop()
        XCTAssertEqual(running(), [false, false])
    }
}
