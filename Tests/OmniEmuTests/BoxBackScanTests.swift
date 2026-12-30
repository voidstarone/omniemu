import AppKit
import XCTest
@testable import OmniEmu

/// Scans of backs that show the spine as well.
@MainActor
final class BoxBackScanTests: XCTestCase {
    /// Stripes of colours, by width.
    private func picture(_ stripes: [(NSColor, Int)], height: Int) throws -> Data {
        let width = stripes.map(\.1).reduce(0, +)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        var x = 0
        for (colour, width) in stripes {
            context.setFillColor(colour.cgColor)
            context.fill(CGRect(x: x, y: 0, width: width, height: height))
            x += width
        }
        return try XCTUnwrap(ImageShrinker.png(XCTUnwrap(context.makeImage())))
    }

    private func size(_ data: Data) throws -> [Int] {
        let image = try XCTUnwrap(ImageShrinker.image(from: data))
        return [image.width, image.height]
    }

    private func colour(_ data: Data) throws -> NSColor {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        return try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
    }

    func testAFlatInlayLosesBothSpinesAndGivesTheRightOne() throws {
        let scan = try XCTUnwrap(BoxBackScan(
            separating: picture([(.red, 65), (.white, 1380), (.blue, 65)], height: 1180), layout: .inlay
        ))
        XCTAssertEqual(try Double(size(scan.back)[0]), 1380, accuracy: 6)
        XCTAssertEqual(try Double(size(scan.spine)[0]), 65, accuracy: 4)
        XCTAssertGreaterThan(try colour(scan.spine).blueComponent, 0.9)
        XCTAssertLessThan(try colour(scan.spine).redComponent, 0.2)
    }

    func testAnInlayWithOneThickSpineIsCutAtItsEdge() throws {
        let scan = try XCTUnwrap(BoxBackScan(separating: picture([(.white, 1357), (.blue, 153)], height: 1180), layout: .inlay))
        XCTAssertEqual(try Double(size(scan.back)[0]), 1357, accuracy: 6)
        XCTAssertEqual(try Double(size(scan.spine)[0]), 153, accuracy: 6)
    }

    func testAWideInlayHasWideSpines() throws {
        let scan = try XCTUnwrap(BoxBackScan(separating: picture([(.white, 1450), (.blue, 120)], height: 1180), layout: .inlay))
        XCTAssertEqual(try Double(size(scan.spine)[0]), 120, accuracy: 6)
        XCTAssertEqual(try Double(size(scan.back)[0]), 1330, accuracy: 12, "the left one goes without an edge to see")
    }

    func testAnInlayWithoutSpinesStaysWhole() throws {
        XCTAssertNil(BoxBackScan(separating: try picture([(.white, 1380)], height: 1180), layout: .inlay))
    }

    func testASleeveIsCutAtTheEdgeOfItsSpine() throws {
        let picture = try picture([(.white, 705), (.blue, 80)], height: 1000)
        let scan = try XCTUnwrap(BoxBackScan(separating: picture, layout: .sleeve(aspect: 0.705)))
        XCTAssertEqual(try Double(size(scan.back)[0]), 705, accuracy: 4)
        XCTAssertEqual(try Double(size(scan.spine)[0]), 80, accuracy: 4)
        XCTAssertNil(BoxBackScan(separating: picture, layout: .sleeve(aspect: 0.785)), "as wide as the cover")
    }

    func testAWiderBackWithoutAnEdgeStaysWhole() throws {
        XCTAssertNil(BoxBackScan(separating: try picture([(.white, 785)], height: 1000), layout: .sleeve(aspect: 0.705)))
    }

    func testTheSpineStandsInOnlyWhereOneIsMissing() throws {
        let back = try picture([(.red, 65), (.white, 1380), (.blue, 65)], height: 1180)
        let own = Data([1])
        XCTAssertNotNil(BoxScans(back: back).separated(by: .inlay, fillsSpine: true).spine)
        XCTAssertNil(BoxScans(back: back).separated(by: .inlay, fillsSpine: false).spine, "the user wants none")
        XCTAssertEqual(BoxScans(back: back, spine: own).separated(by: .inlay, fillsSpine: true).spine, own)
        XCTAssertNotEqual(BoxScans(back: back).separated(by: .inlay, fillsSpine: false).back, back)
        XCTAssertEqual(BoxScans(spine: own).separated(by: .inlay, fillsSpine: true), BoxScans(spine: own))
    }

    func testOnlyCasesHaveALayoutToGoBy() {
        XCTAssertEqual(GamePackaging.of(consoleKey: "psx", coverAspect: 1).backLayout(coverAspect: 1), .inlay)
        XCTAssertEqual(GamePackaging.of(consoleKey: "ps2", coverAspect: 0.7).backLayout(coverAspect: 0.7), .sleeve(aspect: 0.7))
        XCTAssertNil(GamePackaging.of(consoleKey: "snes", coverAspect: 1.4).backLayout(coverAspect: 1.4))
    }
}
