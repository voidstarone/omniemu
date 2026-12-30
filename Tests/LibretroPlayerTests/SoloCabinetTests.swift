import XCTest
@testable import LibretroPlayerLib

final class SoloCabinetTests: XCTestCase {
    private let views = [
        CGSize(width: 1920, height: 1080), CGSize(width: 1920, height: 1200), CGSize(width: 3440, height: 1440),
        CGSize(width: 1024, height: 768),
    ]
    private let ratios = [0.6, 3.0 / 4, 1, 4.0 / 3, 1.6, 16.0 / 9, 2.4]

    private func framing(_ art: SoloCabinetArt, slots: Int = 2) throws -> any CabinetFraming {
        try XCTUnwrap(art.framing(for: .sole, coinSlots: slots))
    }

    func testEveryGameKeepsItsShapeWithinTheOpening() throws {
        for (art, view) in SoloCabinetArt.all.flatMap({ art in views.map { (art, $0) } }) {
            for ratio in ratios {
                let place = try framing(art).placement(aspectRatio: ratio, in: view)
                XCTAssertEqual(place.center.x, 0)
                XCTAssertLessThan(place.extent.x, 1)
                XCTAssertLessThan(abs(place.center.y) + place.extent.y, 1)
                XCTAssertEqual(place.extent.x * view.width / (place.extent.y * view.height), ratio, accuracy: 1e-6)
            }
        }
    }

    func testTheCabinetIsAsWideAsTheGameNeeds() throws {
        let view = views[0], upright = SoloCabinetArt.upright
        for ratio in [3.0 / 4, 4.0 / 3, 16.0 / 9] {
            let art = try framing(upright).artPlacement(aspectRatio: ratio, in: view)
            let scale = art.frame.height / upright.size.height
            // The opening's edge in the uncut picture, moved inwards by the cut.
            let edge = upright.screenHeight * 16 / 9 / 2 - art.cut.width * upright.size.width
            let place = try framing(upright).placement(aspectRatio: ratio, in: view)
            XCTAssertEqual(place.extent.x * view.width / 2, edge * scale, accuracy: 1e-6)
            XCTAssertEqual(art.frame.width, (upright.size.width * (1 - 2 * art.cut.width)) * scale, accuracy: 1e-6)
            // The corners of the opening are never blended with the middle.
            XCTAssertLessThan((art.cut.start + art.cut.blend) * upright.size.width, edge - 0.22)
        }
        XCTAssertEqual(try framing(upright).artPlacement(aspectRatio: 16.0 / 9, in: view).cut.width, 0, accuracy: 1e-12)
        XCTAssertEqual(try framing(.timeCrisis).artPlacement(aspectRatio: 1, in: view).cut.width, 0, "it has one width")
    }

    func testTheCoinSlotAndTheMarqueeAreInViewAndOffTheScreen() throws {
        for (art, view) in SoloCabinetArt.all.flatMap({ art in views.map { (art, $0) } }) {
            for ratio in ratios {
                let framing = try framing(art)
                let screen = framing.placement(aspectRatio: ratio, in: view)
                XCTAssertFalse(framing.coinSlots(aspectRatio: ratio, in: view).isEmpty)
                for slot in framing.coinSlots(aspectRatio: ratio, in: view) {
                    XCTAssertLessThan(slot.lens.center.y + slot.lens.extent.y, 1)
                    XCTAssertGreaterThan(slot.target.center.y - slot.target.extent.y, screen.center.y + screen.extent.y)
                }
                for shape in [2.0, 30] {
                    let words = framing.marquee(shape: shape, aspectRatio: ratio, in: view)
                    XCTAssertGreaterThan(words.center.y - words.extent.y, -1)
                    XCTAssertLessThan(words.center.y + words.extent.y, screen.center.y - screen.extent.y)
                    XCTAssertEqual(words.extent.x * view.width / (words.extent.y * view.height), shape, accuracy: 1e-6)
                }
            }
        }
    }

    func testTheMarqueeSaysOmniEmuUnlessToldOtherwise() throws {
        func text(_ more: String...) throws -> String {
            try PlayerOptions(
                arguments: ["--core", "/c", "--game", "/g/Pong.zip", "--cabinet", "upright"] + more, support: URL(fileURLWithPath: "/")
            ).marqueeText
        }
        XCTAssertEqual(try text(), "OMNIEMU")
        XCTAssertEqual(try text("--title", "Pong"), "OMNIEMU")
        XCTAssertEqual(try text("--marquee", "Tom's Arcade"), "Tom's Arcade")
        XCTAssertThrowsError(try text("--marquee"))
    }

    func testEveryPlayerHasASlotAsFarAsThereIsRoom() throws {
        func slots(_ art: SoloCabinetArt, _ players: Int, _ ratio: Double) throws -> [CoinSlotPlacement] {
            try framing(art, slots: players).coinSlots(aspectRatio: ratio, in: views[0])
        }
        for players in 1 ... 4 {
            let own = try slots(.upright, players, 4.0 / 3)
            XCTAssertEqual(own.count, players)
            XCTAssertEqual(own.map(\.target.center.x).reduce(0, +), 0, accuracy: 1e-9, "in the middle")
            for (left, right) in zip(own, own.dropFirst()) {
                XCTAssertLessThanOrEqual(left.target.center.x + left.target.extent.x, right.target.center.x - right.target.extent.x + 1e-9)
            }
        }
        XCTAssertEqual(try slots(.upright, 2, 3.0 / 4).count, 2)
        XCTAssertEqual(try slots(.upright, 4, 3.0 / 4).count, 3, "no room for more")
        XCTAssertEqual(try slots(.timeCrisis, 2, 4.0 / 3).count, 1, "played alone")
    }

    func testThereAreNoMoreSlotsThanTheBoardHasSwitches() throws {
        func slots(_ more: String...) throws -> Int {
            let options = try PlayerOptions(
                arguments: ["--core", "/c", "--game", "/g", "--cabinet", "upright", "--players", "3"] + more,
                support: URL(fileURLWithPath: "/")
            )
            return try XCTUnwrap(options.cabinet).coinSlots(aspectRatio: 4.0 / 3, in: views[0]).count
        }
        XCTAssertEqual(try slots(), 3, "not known")
        XCTAssertEqual(try slots("--coin-switches", "1"), 1)
        XCTAssertEqual(try slots("--coin-switches", "4"), 3, "one per player")
        XCTAssertEqual(try slots("--coin-switches", "0"), 0)
        XCTAssertNil(try framing(.upright, slots: 0).coinHeading(aspectRatio: 4.0 / 3, in: views[0]))
        XCTAssertThrowsError(try slots("--coin-switches", "-1"))
    }

    func testAShotAtAPlayersSlotPressesTheirSwitchAndAimingLightsIt() {
        let places = [-0.5, 0.5].map { PicturePlacement(center: SIMD2($0, 0.8), extent: SIMD2(0.1, 0.1)) }
        var slots = CoinSlots(coins: 0, bootDelay: 0)
        func frame(_ x: Double, trigger: Bool) -> [CoinSlots.Glow] {
            var guns = [GunState(), GunState(x: x, y: 0.8)]
            guns[1].trigger = trigger
            slots.take(&guns, at: places)
            XCTAssertFalse(guns[1].trigger && abs(x) == 0.5, "no shot in the game")
            return slots.press(after: 1.0 / 60)
        }
        XCTAssertEqual(frame(0, trigger: false), [.usual, .usual])
        XCTAssertEqual(frame(-0.5, trigger: false), [.aimed, .usual])
        XCTAssertEqual(frame(0.5, trigger: false), [.usual, .aimed])
        XCTAssertEqual(frame(0.5, trigger: true), [.usual, .coinFalling], "whichever gun it is")
        for _ in 0 ..< 60 { _ = frame(0, trigger: false) }
        XCTAssertEqual(frame(0, trigger: false), [.usual, .usual])
    }

    func testACabinetServesOnlyTheSeatsItHas() throws {
        XCTAssertNil(SoloCabinetArt.upright.framing(for: .left, coinSlots: 1))
        XCTAssertNil(TwinCabinetArt.twinShooter.framing(for: .sole, coinSlots: 1))
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--cabinet", "upright"], support: URL(fileURLWithPath: "/")
        )
        XCTAssertEqual(options.cabinet?.art.name, "upright")
        XCTAssertThrowsError(try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--cabinet", "none"], support: URL(fileURLWithPath: "/")
        ))
    }
}
