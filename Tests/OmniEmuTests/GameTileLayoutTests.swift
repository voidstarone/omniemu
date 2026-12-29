import XCTest
@testable import OmniEmu

final class GameTileCaptionsTests: XCTestCase {
    func testBothPartsJoinWithADot() {
        let captions = GameTileCaptions()
        XCTAssertEqual(captions.subtitle(console: "PlayStation 2", year: "2001"), "PlayStation 2 · 2001")
    }

    func testEachPartTogglesSeparately() {
        XCTAssertEqual(
            GameTileCaptions(showConsole: false, showYear: true).subtitle(console: "Arcade", year: "1985"),
            "1985"
        )
        XCTAssertEqual(
            GameTileCaptions(showConsole: true, showYear: false).subtitle(console: "Arcade", year: "1985"),
            "Arcade"
        )
        XCTAssertNil(GameTileCaptions(showConsole: false, showYear: false).subtitle(console: "Arcade", year: "1985"))
    }

    func testMissingPartsAreSkipped() {
        let captions = GameTileCaptions()
        XCTAssertEqual(captions.subtitle(console: "Arcade", year: nil), "Arcade")
        XCTAssertEqual(captions.subtitle(console: "Arcade", year: "  "), "Arcade")
        XCTAssertEqual(captions.subtitle(console: "", year: "1990"), "1990")
        XCTAssertNil(captions.subtitle(console: "", year: nil))
    }

    func testShowsSubtitleWhenEitherPartIsOn() {
        XCTAssertTrue(GameTileCaptions(showConsole: true, showYear: false).showsSubtitle)
        XCTAssertTrue(GameTileCaptions(showConsole: false, showYear: true).showsSubtitle)
        XCTAssertFalse(GameTileCaptions(showConsole: false, showYear: false).showsSubtitle)
    }

    func testDecodingKeepsDefaultsForMissingOrDamagedKeys() throws {
        let missing = try JSONDecoder().decode(GameTileCaptions.self, from: Data("{\"showYear\":false}".utf8))
        XCTAssertEqual(missing, GameTileCaptions(showConsole: true, showYear: false))
        let damaged = try JSONDecoder().decode(GameTileCaptions.self, from: Data("{\"showConsole\":\"no\"}".utf8))
        XCTAssertEqual(damaged, GameTileCaptions())
    }

    func testAppConfigRoundTripsCaptions() throws {
        var config = AppConfig.makeDefault(
            fs: FakeFS(),
            paths: .fixture,
            detectEmulators: { _ in [] }
        )
        config.gameTileCaptions = GameTileCaptions(showConsole: false, showYear: true)
        let data = try PropertyListEncoder().encode(config)
        let decoded = try PropertyListDecoder.forConfig().decode(AppConfig.self, from: data)
        XCTAssertEqual(decoded.gameTileCaptions, config.gameTileCaptions)
    }
}

final class GameTileStyleTests: XCTestCase {
    func testSubtitleLineOnlyTakesRoomWhenShown() {
        let style = GameTileStyle.desktop
        let full = style.itemSize(captions: GameTileCaptions())
        let titleOnly = style.itemSize(captions: GameTileCaptions(showConsole: false, showYear: false))
        XCTAssertEqual(full.width, style.width)
        XCTAssertEqual(titleOnly.width, style.width)
        XCTAssertGreaterThan(full.height, titleOnly.height)
        XCTAssertGreaterThan(titleOnly.height, style.artHeight)
    }

    func testOneEnabledPartSizesLikeBoth() {
        let style = GameTileStyle.cabinet
        XCTAssertEqual(
            style.itemSize(captions: GameTileCaptions(showConsole: false, showYear: true)),
            style.itemSize(captions: GameTileCaptions())
        )
    }
}

final class PosterGeometryTests: XCTestCase {
    private let box = CGRect(x: 0, y: 0, width: 200, height: 200)
    private var targetArea: CGFloat { PosterGeometry.areaFraction * 200 * 200 }

    private func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }

    func testPortraitArtIsCentredOnTheBottomEdge() {
        let rect = PosterGeometry.fittedRect(imageSize: CGSize(width: 300, height: 400), in: box)
        XCTAssertEqual(rect, CGRect(x: 28, y: 0, width: 145, height: 193))
    }

    func testLandscapeArtRestsOnTheBottomEdge() {
        let rect = PosterGeometry.fittedRect(imageSize: CGSize(width: 400, height: 300), in: box)
        XCTAssertEqual(rect, CGRect(x: 4, y: 0, width: 193, height: 145))
    }

    func testSquareArtIsCentred() {
        let rect = PosterGeometry.fittedRect(imageSize: CGSize(width: 500, height: 500), in: box)
        XCTAssertEqual(rect, CGRect(x: 17, y: 0, width: 167, height: 167))
    }

    /// PS2/DVD, Mega Drive, 3:4, square, PS1 jewel case, 4:3, SNES/N64.
    func testCommonCoverShapesGetEqualArea() {
        let aspects: [CGFloat] = [0.71, 0.72, 0.75, 1.0, 1.13, 4.0 / 3.0, 1.4]
        for aspect in aspects {
            let rect = PosterGeometry.fittedRect(imageSize: CGSize(width: aspect * 1000, height: 1000), in: box)
            XCTAssertEqual(area(rect), targetArea, accuracy: targetArea * 0.01, "aspect \(aspect)")
            XCTAssertLessThanOrEqual(rect.maxX, box.maxX)
            XCTAssertLessThanOrEqual(rect.maxY, box.maxY)
        }
    }

    func testExtremeShapesAreScaledDownToFit() {
        let wide = PosterGeometry.fittedRect(imageSize: CGSize(width: 600, height: 300), in: box)
        XCTAssertEqual(wide, CGRect(x: 0, y: 0, width: 200, height: 100))
        let tall = PosterGeometry.fittedRect(imageSize: CGSize(width: 300, height: 600), in: box)
        XCTAssertEqual(tall, CGRect(x: 50, y: 0, width: 100, height: 200))
    }

    func testMissingArtUsesThePlaceholderShape() {
        let rect = PosterGeometry.fittedRect(imageSize: nil, in: box)
        let portrait = PosterGeometry.fittedRect(
            imageSize: CGSize(width: PosterGeometry.placeholderAspect, height: 1),
            in: box
        )
        XCTAssertEqual(rect, portrait)
        XCTAssertEqual(PosterGeometry.fittedRect(imageSize: .zero, in: box), rect)
    }

    func testBoxOffsetIsHonoured() {
        let offsetBox = CGRect(x: 4, y: 0, width: 192, height: 192)
        let rect = PosterGeometry.fittedRect(imageSize: CGSize(width: 1, height: 1), in: offsetBox)
        XCTAssertEqual(rect, CGRect(x: 20, y: 0, width: 161, height: 161))
    }

    func testEmptyBoxYieldsZero() {
        XCTAssertEqual(PosterGeometry.fittedRect(imageSize: CGSize(width: 1, height: 1), in: .zero), .zero)
    }
}
