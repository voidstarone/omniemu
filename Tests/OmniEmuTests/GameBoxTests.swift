import AppKit
import XCTest
@testable import OmniEmu

final class BoxGeometryTests: XCTestCase {
    private func box(yaw: CGFloat = 0, pitch: CGFloat = 0) -> BoxGeometry {
        BoxGeometry(size: CGSize(width: 200, height: 300), depth: 30, yaw: yaw * .pi / 180, pitch: pitch * .pi / 180)
    }

    /// Where a point of a face is seen, from the middle of the box.
    private func seen(_ point: CGPoint, on face: BoxGeometry.Face, of box: BoxGeometry) -> CGPoint {
        let own = box.size(of: face)
        let t = box.transform(of: face)
        let w = point.x * t.m14 + point.y * t.m24 + t.m44
        return CGPoint(
            x: (point.x * t.m11 + point.y * t.m21 + t.m41) / w - own.width / 2,
            y: (point.x * t.m12 + point.y * t.m22 + t.m42) / w - own.height / 2
        )
    }

    func testUnturnedOnlyTheFrontShowsExactlyInPlace() {
        XCTAssertEqual(box().visibleFaces, [.front])
        let corner = seen(.zero, on: .front, of: box())
        XCTAssertEqual(corner.x, -100, accuracy: 0.001)
        XCTAssertEqual(corner.y, -150, accuracy: 0.001)
        XCTAssertEqual(box().brightness(of: .front), 1, accuracy: 0.001)
    }

    func testTurningShowsTheSpineOnTheLeftThenTheBack() {
        let turned = box(yaw: 28)
        XCTAssertEqual(turned.visibleFaces, [.front, .spine])
        // The spine's right edge is the front's left one.
        for y in [CGFloat(0), 300] {
            let spine = seen(CGPoint(x: 30, y: y), on: .spine, of: turned)
            let front = seen(CGPoint(x: 0, y: y), on: .front, of: turned)
            XCTAssertEqual(spine.x, front.x, accuracy: 0.001)
            XCTAssertEqual(spine.y, front.y, accuracy: 0.001)
        }
        XCTAssertLessThan(
            seen(CGPoint(x: 0, y: 150), on: .spine, of: turned).x, seen(CGPoint(x: 30, y: 150), on: .spine, of: turned).x,
            "not mirrored"
        )
        XCTAssertEqual(box(yaw: 180).visibleFaces, [.back])
        let back = box(yaw: 180)
        XCTAssertLessThan(seen(.zero, on: .back, of: back).x, seen(CGPoint(x: 200, y: 0), on: .back, of: back).x, "not mirrored")
        XCTAssertEqual(box(pitch: 30).visibleFaces, [.front, .bottom])
        XCTAssertEqual(box(pitch: -30).visibleFaces, [.front, .top])
    }

    func testRoundCornersBendBetweenTheSidesInView() {
        XCTAssertEqual(box(yaw: 28).visibleCornerStrips.count, 0, "square")
        var round = box(yaw: 28)
        round.cornerRadius = 10
        let strips = round.visibleCornerStrips
        XCTAssertFalse(strips.isEmpty)
        // Those next to the spine, on the left; none on the far side.
        for strip in strips {
            let t = strip.transform
            let (x, y) = (strip.size.width / 2, strip.size.height / 2)
            let w = x * t.m14 + y * t.m24 + t.m44
            XCTAssertLessThan((x * t.m11 + y * t.m21 + t.m41) / w - x, 0)
        }
        XCTAssertTrue(BoxGeometry(size: CGSize(width: 200, height: 300), depth: 30, yaw: 0, pitch: 0, cornerRadius: 10).visibleCornerStrips.isEmpty)
    }

    func testDepthAndSidewaysBacksComeFromTheScans() {
        XCTAssertEqual(BoxGeometry.depthRatio(spine: CGSize(width: 150, height: 1500)), 0.1, accuracy: 0.001)
        XCTAssertEqual(BoxGeometry.depthRatio(spine: CGSize(width: 900, height: 900)), 0.35, accuracy: 0.001)
        XCTAssertEqual(BoxGeometry.depthRatio(spine: nil), BoxGeometry.usualDepth)
        let portrait = CGSize(width: 1525, height: 2100)
        XCTAssertTrue(BoxGeometry.isSideways(CGSize(width: 2100, height: 1486), on: portrait))
        XCTAssertFalse(BoxGeometry.isSideways(portrait, on: portrait))
        XCTAssertFalse(BoxGeometry.isSideways(CGSize(width: 640, height: 570), on: CGSize(width: 1300, height: 1328)))
    }
}

final class GamePackagingTests: XCTestCase {
    func testEachConsoleHasItsPackaging() {
        XCTAssertEqual(GamePackaging.of(consoleKey: "psx", coverAspect: 1), .jewelCase(hingeText: "PlayStation"))
        XCTAssertEqual(GamePackaging.of(consoleKey: "ps2", coverAspect: 0.7), .keepCase(.black))
        XCTAssertEqual(GamePackaging.of(consoleKey: "wii", coverAspect: 0.7), .keepCase(.white))
        XCTAssertEqual(GamePackaging.of(consoleKey: "wiiu", coverAspect: 0.7), .keepCase(.blue))
        XCTAssertEqual(GamePackaging.of(consoleKey: "nds", coverAspect: 1.1), .dsCase, "wider than high")
        XCTAssertEqual(GamePackaging.of(consoleKey: "ps3", coverAspect: 0.866), .blurayCase)
        XCTAssertEqual(GamePackaging.of(consoleKey: "genesis", coverAspect: 0.72), .clamshell)
        XCTAssertEqual(GamePackaging.of(consoleKey: "sms", coverAspect: 0.72), .clamshell)
        XCTAssertEqual(GamePackaging.of(consoleKey: "nes", coverAspect: 0.7), .carton)
        XCTAssertEqual(GamePackaging.of(consoleKey: "arcade", coverAspect: 0.7), .bare)
    }

    func testAPictureOfAnotherShapeGetsNoCase() {
        XCTAssertEqual(GamePackaging.of(consoleKey: "psx", coverAspect: 0.5), .carton, "a longbox")
        XCTAssertEqual(GamePackaging.of(consoleKey: "ps2", coverAspect: 1.33), .carton, "a screenshot")
        XCTAssertEqual(GamePackaging.of(consoleKey: "genesis", coverAspect: 1.33), .carton, "a screenshot")
    }

    func testAPlayStation3CaseHasTheShapeOfABluRayCase() {
        let packaging = GamePackaging.blurayCase
        XCTAssertEqual(packaging.aspect(aroundCover: 129.0 / 149), 135.0 / 171, accuracy: 0.01)
        let cover = packaging.pictureRect(margins: packaging.front, in: CGSize(width: 135, height: 171))
        XCTAssertEqual(cover.height, 149, accuracy: 1)
        XCTAssertGreaterThan(cover.minY, 13, "room for the raised marks")
    }

    func testASleeveGoesRoundTheSpineWithoutAGap() {
        for packaging in [GamePackaging.keepCase(.black), .blurayCase, .clamshell] {
            XCTAssertEqual(packaging.front.left, 0)
            XCTAssertEqual(packaging.back.right, 0, "seen from behind")
            XCTAssertEqual(packaging.back.left, packaging.front.right)
        }
    }

    func testTheCaseGoesAroundTheCoverWithoutMovingIt() {
        let cover = CGRect(x: 100, y: 50, width: 200, height: 200)
        let jewel = GamePackaging.jewelCase()
        let whole = jewel.outerRect(aroundCover: cover)
        XCTAssertEqual(whole.width / whole.height, jewel.aspect(aroundCover: 1), accuracy: 0.001)
        XCTAssertEqual(whole.width / whole.height, 142.0 / 125, accuracy: 0.03, "as the real case")
        let picture = jewel.pictureRect(margins: jewel.front, in: whole.size)
        XCTAssertEqual(whole.minX + picture.minX, cover.minX, accuracy: 0.001)
        XCTAssertEqual(whole.minY + picture.minY, cover.minY, accuracy: 0.001)
        XCTAssertEqual(picture.width, 200, accuracy: 0.001)
        XCTAssertEqual(picture.height, 200, accuracy: 0.001)
        XCTAssertEqual(GamePackaging.bare.outerRect(aroundCover: cover), cover)
    }

    func testTheRestingAngleShowsTheSpine() {
        let box = BoxGeometry(size: CGSize(width: 226, height: 208), depth: 16, yaw: GamePackaging.restingYaw * .pi / 180, pitch: 0)
        XCTAssertEqual(box.visibleFaces, [.front, .spine])
    }
}

@MainActor
final class BoxScanTests: XCTestCase {
    private struct FixedLookup: BoxScanLookup {
        let scans: [BoxScanFiles]
        func boxScans(consoleKey: String, titles: [String]) async -> AgentLookup<[BoxScanFiles]> { .found(scans) }
    }

    private actor Requests {
        var urls: [String] = []
        func add(_ url: URL) { urls.append(url.absoluteString) }
    }

    private struct PictureServer: HTTPClient {
        let requests = Requests()
        let data: Data
        func get(_ url: URL) async -> HTTPResponse {
            await requests.add(url)
            return .ok(data)
        }
    }

    private let usa = BoxScanFiles(region: "North America", back: "us-b.jpg", spine: "us-s.jpg")
    private let spain = BoxScanFiles(region: "Spain", back: "es-b.jpg", spine: "es-s.jpg")
    private let japan = BoxScanFiles(region: "Japan", back: "jp-b.jpg", spine: "jp-s.jpg")

    private func png(_ width: Int, _ height: Int) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private func query(_ name: String, serial: String? = nil, console: String = "ps2") -> AgentQuery {
        AgentQuery(game: .fixture(shortName: name, serial: serial, consoleKey: console, consoleTitle: console))
    }

    func testTheBoxComesFromTheGamesOwnMarket() {
        let all = [japan, spain, usa]
        XCTAssertEqual(BoxScanChoice.best(of: all, for: query("a", serial: "SLUS-20001")), usa)
        XCTAssertEqual(BoxScanChoice.best(of: all, for: query("a", serial: "SCES-53286")), spain)
        XCTAssertEqual(BoxScanChoice.best(of: all, for: query("a", serial: "SLPM-60001")), japan)
        XCTAssertEqual(BoxScanChoice.best(of: all, for: query("a", serial: "GALP01", console: "gamecube")), spain)
        XCTAssertEqual(BoxScanChoice.best(of: all, for: query("Sonic (Japan)", console: "genesis")), japan)
        XCTAssertEqual(BoxScanChoice.best(of: all, for: query("Sonic", console: "genesis")), usa)
        XCTAssertNil(BoxScanChoice.best(of: [], for: query("Sonic")))
    }

    func testTheBackNeverComesFromAnotherMarketThanTheFront() {
        let genesisFront = BoxScanFiles(region: "North America", front: "genesis.jpg")
        let megaDrive = BoxScanFiles(region: "Europe", front: "md.jpg", back: "md-b.jpg", spine: "md-s.jpg")
        XCTAssertNil(BoxScanChoice.best(of: [genesisFront, megaDrive], for: query("Sonic", console: "genesis")))
        XCTAssertEqual(BoxScanChoice.best(of: [genesisFront, megaDrive], for: query("Sonic (Europe)", console: "genesis")), megaDrive)
        XCTAssertEqual(BoxScanChoice.best(of: [megaDrive], for: query("Sonic", console: "genesis")), megaDrive, "the front is European too")

        let backOnly = BoxScanFiles(region: "North America", back: "us-b.jpg")
        XCTAssertEqual(
            BoxScanChoice.best(of: [backOnly, megaDrive], for: query("Sonic (USA)", console: "genesis"))?.back, "us-b.jpg",
            "a back without a spine beats a whole box from elsewhere"
        )
    }

    func testAMatchSaysWhereTheCoverIsFrom() {
        let game = GameDefinition.fixture(shortName: "Sonic (USA)", consoleKey: "genesis")
        XCTAssertEqual(BoxScanChoice.best(of: [usa, spain], for: AgentQuery(game: game, matchName: "Sonic (Europe)")), spain)
    }

    func testScansAreShrunkAndDownloadedOnce() async throws {
        let server = try PictureServer(data: png(100, 3200))
        let store = BoxScanStore(directory: AppPaths.fixture.boxScanDirectory, http: server, fs: FakeFS())
        let finder = BoxScanFinder(lookup: FixedLookup(scans: [usa]), store: store, covers: { _ in true })
        let first = await finder.scans(for: query("a"))
        let again = await finder.scans(for: query("a"))
        XCTAssertEqual(first, again)
        let spine = try XCTUnwrap(first?.spine.flatMap(NSBitmapImageRep.init(data:)))
        XCTAssertEqual(spine.pixelsHigh, 1600)
        let urls = await server.requests.urls
        XCTAssertEqual(Set(urls), ["https://images.launchbox-app.com/us-b.jpg", "https://images.launchbox-app.com/us-s.jpg"])
        XCTAssertEqual(urls.count, 2)
    }

    func testNothingIsAskedForOddNamesOrASourceThatIsOff() async throws {
        let server = try PictureServer(data: png(10, 10))
        let store = BoxScanStore(directory: AppPaths.fixture.boxScanDirectory, http: server, fs: FakeFS())
        let odd = BoxScanFiles(region: "", back: "../../config.plist", spine: nil)
        let fromOdd = await BoxScanFinder(lookup: FixedLookup(scans: [odd]), store: store, covers: { _ in true }).scans(for: query("a"))
        let whenOff = await BoxScanFinder(lookup: FixedLookup(scans: [usa]), store: store, covers: { _ in false }).scans(for: query("a"))
        XCTAssertNil(fromOdd)
        XCTAssertNil(whenOff)
        let urls = await server.requests.urls
        XCTAssertEqual(urls, [])
    }

    func testAnIndexWithoutBoxesStillReads() throws {
        let old = Data(#"{"year":"2001","genre":"Shooter"}"#.utf8)
        XCTAssertEqual(
            try JSONDecoder().decode(LaunchBoxEntry.self, from: old), LaunchBoxEntry(metadata: GameMetadata(year: "2001", genre: "Shooter"))
        )
        let entry = LaunchBoxEntry(
            metadata: GameMetadata(year: "2001"), pictures: [
                LaunchBoxPicture(kind: .boxBack, region: usa.region, file: "us-b.jpg"),
                LaunchBoxPicture(kind: .boxSpine, region: usa.region, file: "us-s.jpg"),
            ]
        )
        XCTAssertEqual(entry.boxes, [usa])
        XCTAssertEqual(try JSONDecoder().decode(LaunchBoxEntry.self, from: JSONEncoder().encode(entry)), entry)
    }

    func testBoxesAreForGamesThatCameInOneAndCanBeSwitchedOff() {
        let model = HomeModel.fixture()
        let console = query("a").game
        XCTAssertTrue(model.showsBox(for: console))
        XCTAssertFalse(model.showsBox(for: query("pong", console: "arcade").game))
        model.showsBoxesIn3D = false
        XCTAssertFalse(model.showsBox(for: console))
    }
}
