import AppKit
import XCTest
@testable import OmniEmu

@MainActor
final class TVBoxesTests: XCTestCase {
    private final class FixedScans: BoxScanFinding {
        let scans: BoxScans
        init(_ scans: BoxScans) { self.scans = scans }
        func boxScans(for game: GameDefinition, backLayout: BoxBackLayout?) async -> BoxScans? { scans }
    }

    private func picture(_ size: CGSize) throws -> Data {
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.systemRed.setFill()
            rect.fill()
            return true
        }
        return try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]))
    }

    private func pixels(_ data: Data?) throws -> CGSize {
        let picture = try XCTUnwrap(data.flatMap(NSBitmapImageRep.init(data:)))
        return CGSize(width: picture.pixelsWide, height: picture.pixelsHigh)
    }

    func testTheSidesOfABoxFitTogether() async throws {
        let scans = try BoxScans(back: picture(CGSize(width: 140, height: 200)), spine: picture(CGSize(width: 40, height: 200)))
        let boxes = TVBoxesImpl(model: .fixture(boxScans: FixedScans(scans)))
        let snes = GameDefinition.fixture(shortName: "snes", consoleKey: "snes")
        let found = await boxes.shape(of: snes)
        let shape = try XCTUnwrap(found)
        XCTAssertEqual(shape.depth, 0.2, accuracy: 0.001, "as the scan of the spine")
        XCTAssertEqual(shape.cornerRadius, 0)
        for (side, size) in [
            (TVBoxSide.front, CGSize(width: shape.width, height: 1)), (.back, CGSize(width: shape.width, height: 1)),
            (.spine, CGSize(width: shape.depth, height: 1)), (.right, CGSize(width: shape.depth, height: 1)),
            (.top, CGSize(width: shape.width, height: shape.depth)), (.bottom, CGSize(width: shape.width, height: shape.depth)),
        ] {
            let data = await boxes.side(side, of: snes, height: 200, scale: 2)
            let drawn = try pixels(data)
            XCTAssertEqual(drawn.width, size.width * 400, accuracy: 1.5, side.rawValue)
            XCTAssertEqual(drawn.height, size.height * 400, accuracy: 1.5, side.rawValue)
        }
        let corner = await boxes.side(.corner, of: snes, height: 200, scale: 2)
        XCTAssertNil(corner, "square")
    }

    func testARoundCaseHasSomethingForItsCorners() async throws {
        let boxes = TVBoxesImpl(model: .fixture())
        let game = GameDefinition.fixture(shortName: "ps3", consoleKey: "ps3")
        let found = await boxes.shape(of: game)
        XCTAssertGreaterThan(try XCTUnwrap(found).cornerRadius, 0)
        let corner = await boxes.side(.corner, of: game, height: 200, scale: 1)
        XCTAssertNotNil(corner)
    }

    func testArcadeGamesAndFlatCoversHaveNoBox() async {
        let model = HomeModel.fixture()
        let boxes = TVBoxesImpl(model: model)
        let arcade = await boxes.shape(of: .fixture(consoleKey: "arcade"))
        XCTAssertNil(arcade)
        model.showsBoxesIn3D = false
        let flat = await boxes.shape(of: .fixture(consoleKey: "ps2"))
        XCTAssertNil(flat)
    }
}
