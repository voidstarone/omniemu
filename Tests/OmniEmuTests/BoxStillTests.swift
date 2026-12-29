import SwiftUI
import XCTest
@testable import OmniEmu

@MainActor
final class BoxStillTests: XCTestCase {
    private func cover(_ color: NSColor = .systemRed, width: Int = 1400, height: Int = 2000) throws -> NSImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: width, height: height))
    }

    private func request(_ cover: NSImage?, _ packaging: GamePackaging = .keepCase(.black), scale: CGFloat = 2, colorScheme: ColorScheme = .dark) -> BoxStillRequest {
        BoxStillRequest(
            cover: cover, packaging: packaging, title: "Jak X", size: CGSize(width: 120, height: 170), cornerRadius: 5, scale: scale,
            colorScheme: colorScheme
        )
    }

    func testAStillHasRoomForItsShadowAtTheScaleOfTheScreen() async throws {
        let still = await BoxStillsImpl().still(for: request(try cover()))
        let image = try XCTUnwrap(still?.image)
        XCTAssertEqual(image.width, Int(120 + 2 * BoxStill.margin) * 2)
        XCTAssertEqual(image.height, Int(170 + 2 * BoxStill.margin) * 2)
        let middle = NSBitmapImageRep(cgImage: image).colorAt(x: image.width / 2, y: image.height * 3 / 4)?.usingColorSpace(.sRGB)
        XCTAssertGreaterThan(try XCTUnwrap(middle).redComponent, 0.6, "the cover is on it")
    }

    func testABoxIsDrawnOnceUntilItLooksDifferent() async throws {
        let stills = BoxStillsImpl()
        let cover = try cover()
        let first = await stills.still(for: request(cover))
        let again = await stills.still(for: request(cover))
        XCTAssertTrue(try XCTUnwrap(first).image === XCTUnwrap(again).image)
        let bare = await stills.still(for: request(cover, .bare))
        XCTAssertFalse(try XCTUnwrap(first).image === XCTUnwrap(bare).image)
        let light = await stills.still(for: request(cover, colorScheme: .light))
        XCTAssertFalse(try XCTUnwrap(first).image === XCTUnwrap(light).image)
        let other = await stills.still(for: request(try self.cover(.systemBlue)))
        XCTAssertFalse(try XCTUnwrap(first).image === XCTUnwrap(other).image)
    }

    func testNothingIsDrawnForATileThatIsGone() async throws {
        let stills = BoxStillsImpl()
        let request = request(try cover())
        let task = Task { await stills.still(for: request) }
        task.cancel()
        let still = await task.value
        XCTAssertNil(still)
    }

    func testLightWandersOverPlasticButNotOverCard() throws {
        let cover = try cover(width: 70, height: 100)
        func pixels(_ packaging: GamePackaging, yaw: Double) throws -> Data {
            let renderer = ImageRenderer(
                content: PackagedCoverView(packaging: packaging, image: cover, title: "", light: PackagingLight(yaw: yaw))
                    .frame(width: 70, height: 100)
            )
            return try XCTUnwrap(renderer.cgImage?.dataProvider?.data as Data?)
        }
        XCTAssertEqual(try pixels(.carton, yaw: 0), try pixels(.carton, yaw: 28))
        XCTAssertNotEqual(try pixels(.keepCase(.black), yaw: 0), try pixels(.keepCase(.black), yaw: 28))
    }
}
