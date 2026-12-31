import PlayerControl
import XCTest
@testable import LibretroPlayerLib

final class LinkedPlayTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws { directory = try scratchFolder() }

    private let arguments = [
        "--core", "/c", "--game", "/roms/timecrs2.zip", "--set", "timecrs2", "--linked", ":JVS_PLAYER1=16384", "--cabinet", "twin_shooter",
    ]

    private func options(_ more: [String] = []) throws -> PlayerOptions {
        try PlayerOptions(arguments: arguments + more, support: directory)
    }

    func testTheTwoPlayersShareAPortAndNothingElse() throws {
        var left = try options()
        left.connect(through: 4711)
        let right = try options(LinkedPlay.followerArguments(port: 4711))
        XCTAssertEqual([left.seat, right.seat], [.left, .right])
        XCTAssertNotEqual(left.savesDirectory, right.savesDirectory)
        XCTAssertNotEqual(left.statesDirectory, right.statesDirectory)
        XCTAssertEqual(left.arcadeSet?.link?.port, right.arcadeSet?.link?.port)
        XCTAssertThrowsError(try options(["--follow"]), "without a port")
        XCTAssertThrowsError(try PlayerOptions(arguments: ["--core", "/c", "--game", "/g", "--linked", "\"><x=1"], support: directory))
    }

    func testOnlyTheRightBoardHasItsSwitchSet() throws {
        for (follows, name) in [(false, "left"), (true, "right")] {
            var options = try options(follows ? LinkedPlay.followerArguments(port: 4711) : [])
            options.connect(through: 4711)
            let folder = directory.appendingPathComponent(name, isDirectory: true)
            try RealDisk.files.createDirectory(at: folder, withIntermediateDirectories: true)
            let game = directory.appendingPathComponent("timecrs2.zip")
            try RealDisk.files.writeData(Data(), to: game, options: [])
            _ = try ArcadeLaunchFiles(disk: RealDisk.files).write(
                starting: XCTUnwrap(options.arcadeSet), of: game, saves: options.savesDirectory, hidesCrosshairs: true, to: folder
            )
            let settings = String(decoding: try RealDisk.files.readData(from: folder.appendingPathComponent("mame.ini")), as: UTF8.self)
            XCTAssertTrue(settings.contains(follows ? "comm_remoteport \"4711\"" : "comm_localport \"4711\""), settings)
            XCTAssertEqual(settings.contains("cfg_directory \"\(folder.path)\""), follows, settings)
            let switches = folder.appendingPathComponent("timecrs2.cfg")
            XCTAssertEqual(RealDisk.files.fileExists(atPath: switches.path), follows)
            if follows {
                let document = try XMLDocument(contentsOf: switches)
                XCTAssertEqual(try document.nodes(forXPath: "//port/@value").first?.stringValue, "16384")
            }
        }
    }

    func testACoreThatLinksByItselfIsToldInItsOptions() throws {
        let asked = ["--core", "/c", "--game", "/roms/outr2.zip", "--system", "/system", "--linked-options", "number=port"]
        var left = try PlayerOptions(arguments: asked, support: directory)
        left.connect(through: 4711)
        let right = try PlayerOptions(arguments: asked + LinkedPlay.followerArguments(port: 4711), support: directory)
        XCTAssertEqual(left.coreOptions, ["number": "1", "port": "4711"])
        XCTAssertEqual(right.coreOptions, ["number": "2", "port": "4711"])
        // Such a core keeps a board's memory in the system folder.
        XCTAssertEqual(Set([left, right].map(\.systemDirectory.path)), ["/system/Left Cabinet", "/system/Right Cabinet"])
        for text in ["", "a", "a=", "=b", "a=b=c"] {
            XCTAssertThrowsError(try PlayerOptions(arguments: ["--core", "/c", "--game", "/g", "--linked-options", text], support: directory))
        }
    }

    func testADiscSetStartsFromTheImageMAMEKeepsBesideIt() throws {
        let disk = RealDisk.files
        let game = directory.appendingPathComponent("outr2.zip")
        let folder = directory.appendingPathComponent("outr2", isDirectory: true)
        let set = ArcadeSet(name: "outr2", startsDisc: true)
        try disk.writeData(Data(), to: game, options: [])
        XCTAssertThrowsError(try GameFile(set: set, game: game, saves: directory, hidesCrosshairs: false, disk: disk))
        try disk.createDirectory(at: folder, withIntermediateDirectories: true)
        try disk.writeData(Data(), to: folder.appendingPathComponent("gdx-0004a.chd"), options: [])
        let file = try GameFile(set: set, game: game, saves: directory, hidesCrosshairs: false, disk: disk)
        file.discard()
        XCTAssertEqual(file.url.lastPathComponent, "gdx-0004a.chd")
        XCTAssertTrue(disk.fileExists(atPath: file.url.path), "the user's own file")
    }

    func testACabinetWithoutAButtonTakesNoShots() throws {
        let framing = try framing(.twinRacer, .left)
        XCTAssertEqual(framing.coinSlots(aspectRatio: 4.0 / 3, in: halfView(1920, 1080)), [])
    }

    func testMessagesArriveWholeHoweverThePipeCutsThem() {
        let messages: [SeatMessage] = [
            .run(frames: 1, speed: 1.001), .command(.reset), .keepState(Date(timeIntervalSinceReferenceDate: 12345.678901)),
            .loadState("a state 1.state"), .deleteState("b"), .volume(0.25), .filter(.crt), .run(frames: 2, speed: 1),
            .host(.view(PlayerViewport(width: 1280, height: 720, scale: 2, display: 5))), .host(.reset),
        ]
        var reader = SeatMessageReader()
        var read: [SeatMessage] = []
        for byte in messages.flatMap(\.data) { read += reader.read(Data([byte])) }
        XCTAssertEqual(read, messages)
        XCTAssertEqual(reader.read(Data("nonsense\nrun x\n".utf8)), [])
    }

    func testRunsThatWaitedAreJoined() {
        let messages: [SeatMessage] = [.run(frames: 1, speed: 1), .run(frames: 1, speed: 2), .command(.reset), .run(frames: 1, speed: 1)]
        XCTAssertEqual(messages.joiningRuns(), [.run(frames: 2, speed: 2), .command(.reset), .run(frames: 1, speed: 1)])
    }

    func testTheMouseShootsOnlyWhereItPoints() {
        let input = HeldInput(mouseButtons: [0], aimX: -0.5, aimY: 0.25)
        let left = PlayerSeat.left.mouseGun(input), right = PlayerSeat.right.mouseGun(input)
        XCTAssertEqual(left.x, 0)
        XCTAssertEqual(left.y, 0.25)
        XCTAssertTrue(left.trigger)
        XCTAssertLessThan(right.x, -1)
        XCTAssertFalse(right.trigger)
        XCTAssertTrue(PlayerSeat.sole.mouseGun(HeldInput(mouseButtons: [1])).offscreenShot)
    }

    func testEachSeatHasItsOwnPartOfTheWindow() {
        XCTAssertEqual(PlayerSeat.sole.layer(contextID: 7), SharedLayer(contextID: 7, start: 0, width: 1))
        XCTAssertEqual(PlayerSeat.right.layer(contextID: 8), SharedLayer(contextID: 8, start: 0.5, width: 0.5))
    }

    func testEachSeatHasItsOwnGun() {
        let guns = [GunState(x: -0.5, y: 0), GunState(x: 0.5, y: 0)]
        XCTAssertEqual(PlayerSeat.left.own(of: guns).map(PlayerSeat.left.aimed).map(\.x), [0])
        XCTAssertEqual(PlayerSeat.right.own(of: guns).map(PlayerSeat.right.aimed).map(\.x), [0])
        XCTAssertEqual(PlayerSeat.right.own(of: [guns[0]]).count, 0)
        XCTAssertEqual(PlayerSeat.sole.own(of: guns).map(PlayerSeat.sole.aimed).map(\.x), [-0.5, 0.5])
    }

    private func framing(_ art: TwinCabinetArt, _ seat: PlayerSeat) throws -> any CabinetFraming {
        try XCTUnwrap(art.framing(for: seat, coinSlots: 2))
    }

    private func halfView(_ width: Double, _ height: Double) -> CGSize { CGSize(width: width / 2, height: height) }

    func testBothScreensAreInViewAndMeetTheOpenings() throws {
        let views = [halfView(1920, 1080), halfView(1920, 1200), halfView(3440, 1440), halfView(1024, 768)]
        for (art, view) in TwinCabinetArt.all.flatMap({ art in views.map { (art, $0) } }) {
            let placements = try [PlayerSeat.left, .right].map {
                try framing(art, $0).placement(aspectRatio: 4.0 / 3, in: view)
            }
            XCTAssertEqual(placements[0].center.x, -placements[1].center.x, accuracy: 1e-9)
            for place in placements {
                XCTAssertLessThan(abs(place.center.x) + place.extent.x, 1)
                XCTAssertLessThan(abs(place.center.y) + place.extent.y, 1)
                XCTAssertEqual(place.extent.x * view.width / (place.extent.y * view.height), 4.0 / 3, accuracy: 1e-6)
            }
            // The halves of the cabinet meet at the middle of the display.
            XCTAssertEqual(try framing(art, .left).artPlacement(aspectRatio: 4.0 / 3, in: view).frame.midX, view.width)
            XCTAssertEqual(try framing(art, .right).artPlacement(aspectRatio: 4.0 / 3, in: view).frame.midX, 0)
        }
    }

    func testEachPlayersCoinSlotIsInViewAndBesideTheScreen() throws {
        for view in [halfView(1920, 1080), halfView(1920, 1200), halfView(3440, 1440), halfView(1024, 768)] {
            for seat in [PlayerSeat.left, .right] {
                let framing = try framing(.twinShooter, seat)
                let slots = framing.coinSlots(aspectRatio: 4.0 / 3, in: view)
                XCTAssertEqual(slots.count, 1, "the other player's is on the other half")
                let slot = try XCTUnwrap(slots.first), lens = slot.lens, target = slot.target
                XCTAssertLessThan(abs(lens.center.x) + lens.extent.x, 1)
                XCTAssertLessThan(lens.center.y + lens.extent.y, 1)
                XCTAssertLessThan(abs(lens.center.x - target.center.x) + lens.extent.x, target.extent.x)
                let screen = framing.placement(aspectRatio: 4.0 / 3, in: view)
                XCTAssertGreaterThan(target.center.y - target.extent.y, screen.center.y + screen.extent.y)
            }
        }
    }

    func testTheMarqueeIsAboveTheScreens() throws {
        for (art, view) in TwinCabinetArt.all.flatMap({ art in [halfView(1920, 1080), halfView(1920, 1200)].map { (art, $0) } }) {
            let halves = try [PlayerSeat.left, .right].map { try XCTUnwrap(art.framing(for: $0, coinSlots: 2)) }
            for shape in [2.0, 8, 60] {
                let words = halves.map { $0.marquee(shape: shape, aspectRatio: 4.0 / 3, in: view) }
                for (half, place) in zip(halves, words) {
                    let screen = half.placement(aspectRatio: 4.0 / 3, in: view)
                    XCTAssertGreaterThan(place.center.y - place.extent.y, -1, art.name)
                    XCTAssertLessThan(place.center.y + place.extent.y, screen.center.y - screen.extent.y, art.name)
                    XCTAssertEqual(place.extent.x * view.width / (place.extent.y * view.height), shape, accuracy: 1e-6)
                }
                XCTAssertEqual(words[0].center.x, -words[1].center.x, accuracy: 1e-9)
                XCTAssertEqual(words[0].extent, words[1].extent)
                if art.name == "twin_shooter" {
                    XCTAssertEqual(words[0].center.x, 1, accuracy: 1e-9, "one across both halves")
                } else {
                    XCTAssertLessThan(abs(words[0].center.x) + words[0].extent.x, 1, "one for each player")
                }
            }
        }
    }

    func testTheHeadingIsAcrossBothHalves() throws {
        let view = halfView(1920, 1080)
        XCTAssertEqual(try framing(.twinShooter, .left).coinHeading(aspectRatio: 4.0 / 3, in: view)?.center.x, 1)
        XCTAssertEqual(try framing(.twinShooter, .right).coinHeading(aspectRatio: 4.0 / 3, in: view)?.center.x, -1)
        XCTAssertNil(try framing(.twinRacer, .left).coinHeading(aspectRatio: 4.0 / 3, in: view))
    }

    func testEveryPressOfTheCoinSwitchIsOneCoin() {
        var meter = CoinMeter()
        XCTAssertEqual([true, true, false, true, false].map { meter.count([$0]) }, [true, false, false, true, false])
        XCTAssertEqual(meter.coins, 2)
        XCTAssertTrue(meter.count([true, true]), "both players at once")
        XCTAssertFalse(meter.count([true]), "still held, the other pad gone")
        XCTAssertEqual(meter.coins, 4)
    }

    func testTheSlotsSayThePriceGiven() throws {
        let options = try PlayerOptions(
            arguments: ["--core", "/c", "--game", "/g", "--coin-price", "25¢"], support: URL(fileURLWithPath: "/")
        )
        XCTAssertEqual(options.coinPrice, "25¢")
    }

    func testAShotAtTheButtonIsOneCoinAndNoShotInTheGame() {
        let target = PicturePlacement(center: SIMD2(0.8, 0.8), extent: SIMD2(0.1, 0.1))
        var button = CoinButton()
        func shoot(_ x: Double, _ y: Double, trigger: Bool = true) -> (coin: Bool, fires: Bool) {
            var gun = GunState(x: x, y: y)
            gun.trigger = trigger
            let coin = button.slot(shotBy: &gun, at: [target]) != nil
            return (coin, gun.trigger)
        }
        XCTAssertTrue(shoot(0.82, 0.78) == (true, false))
        XCTAssertTrue(shoot(0.8, 0.8) == (false, false), "held")
        XCTAssertTrue(shoot(0, 0) == (false, false), "still the same pull")
        XCTAssertTrue(shoot(0, 0, trigger: false) == (false, false))
        XCTAssertTrue(shoot(0, 0) == (false, true), "at the game")
        XCTAssertTrue(shoot(0.8, 0.8) == (false, true), "swept over the button while firing")
        _ = shoot(0.8, 0.8, trigger: false)
        XCTAssertTrue(shoot(0.8, 0.8).coin)
    }

    func testAimLandsOnTheCabinetsScreen() throws {
        let view = halfView(1920, 1080)
        let place = try framing(.twinShooter, .right).placement(aspectRatio: 4.0 / 3, in: view)
        // The middle of the right screen, measured on the whole display.
        let display = GunState(x: (place.center.x + 1) / 2, y: place.center.y)
        let gun = PlayerSeat.right.aimed(display).aimed(at: place)
        XCTAssertEqual(gun.x, 0, accuracy: 1e-9)
        XCTAssertEqual(gun.y, 0, accuracy: 1e-9)
    }

    // MARK: - On the TV

    func testTheOtherBoardsPicturesAndSoundArriveWhole() {
        let packets: [SidePacket] = [.picture(0x0102_0304), .sound([1, -2, .max, .min]), .coins(300), .sound([])]
        let data = packets.reduce(Data()) { $0 + $1.data }
        var reader = SidePacket.Reader()
        // In pieces that end anywhere.
        let read = stride(from: 0, to: data.count, by: 3).flatMap { reader.read(data[$0 ..< min($0 + 3, data.count)]) }
        XCTAssertTrue(read == packets)
    }

    func testBothBoardsAreHeardEachAtItsSide() {
        var mixer = SeatMixer()
        XCTAssertTrue(mixer.mix([100, 100], pan: -0.5, otherPan: 0.5) == [100, 50])
        mixer.add([10, 10, 20, 20])
        XCTAssertTrue(mixer.mix([100, 100], pan: -0.5, otherPan: 0.5) == [105, 60])
        XCTAssertTrue(mixer.mix([.max, 0, 0, 0], pan: 0, otherPan: 0) == [.max, 20, 0, 0])
    }

    func testTheOtherBoardsSoundDoesNotPileUp() {
        var mixer = SeatMixer()
        for frame in 0 ..< 100 { mixer.add([Int16](repeating: Int16(frame), count: 1600)) }
        XCTAssertTrue(mixer.mix([0, 0], pan: 0, otherPan: 0) == [95, 95])
    }

    func testTheOtherBoardGetsTheTVsGuns() throws {
        let packet = StreamPacket(session: 1, kind: .gun, payload: Data([2, 1, 0xFF, 0x0F, 0, 0, 0, 0, 0, 0, 1, 2]))
        let gun = try XCTUnwrap(StreamedGun(packet))
        var reader = SeatMessageReader()
        let sent: [SeatMessage] = [.tvInput(StreamedInput(guns: [gun])), .tvInput(StreamedInput())]
        XCTAssertTrue(reader.read(sent.reduce(Data()) { $0 + $1.data }) == sent)
        let late: [SeatMessage] = [.run(frames: 1, speed: 1), .tvInput(StreamedInput(guns: [gun])), .run(frames: 1, speed: 1)]
        XCTAssertTrue(late.joiningRuns() == [.tvInput(StreamedInput(guns: [gun])), .run(frames: 2, speed: 1)])
    }
}
