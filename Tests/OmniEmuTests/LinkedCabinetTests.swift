import XCTest
@testable import OmniEmu

@MainActor
final class LinkedCabinetTests: XCTestCase {
    private final class Choice: LinkedPlayChoosing {
        var isLinked = true
        func playsLinked(_ game: GameDefinition) -> Bool { isLinked }
    }

    private final class RecordingLauncher: GameLauncher {
        let isRunning = false
        let launchedPID: Int32? = nil
        var onTermination: (() -> Void)?
        private(set) var linked: [Bool] = []
        func launch(_ game: GameDefinition, lightGuns: Bool) -> Bool {
            linked.append(game.isPlayedLinked)
            return true
        }
        func terminate() {}
    }

    private final class Provider: EmulatorProvider {
        let id = BackendID.libretro
        let displayName = "Player"
        let launcher: GameLauncher
        init(launcher: GameLauncher) { self.launcher = launcher }
        func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) { completion([]) }
    }

    func testAGameIsPlayedAloneOnTheUsualCoreUnlessLinked() throws {
        let game = GameDefinition.linkedCabinetFixture
        try XCTSkipIf(LinkedCabinet.cabinet(for: game) == nil, "no core for this Mac")
        let linked = try XCTUnwrap(game.linkedVariant)
        XCTAssertEqual(linked.id, game.id)
        XCTAssertEqual(LibretroRunChoice.core(for: game), .mame)
        XCTAssertNil(LibretroRunChoice.linkedCabinet(for: game))
        XCTAssertEqual(LibretroRunChoice.core(for: linked), .namcoSystem23)
        XCTAssertNotNil(LibretroRunChoice.linkedCabinet(for: linked.loading(from: URL(fileURLWithPath: "/local/timecrs2.zip"))))
        XCTAssertEqual(LibretroRunChoice.cores(for: game), [.mame, .namcoSystem23], "both are fetched ahead")
    }

    func testAGameMAMEDoesNotRunKeepsItsCoreAlone() throws {
        let game = GameDefinition.fixture(emulatorID: BackendID.libretro, launchName: "outr2", consoleKey: "arcade")
        try XCTSkipIf(LinkedCabinet.cabinet(for: game) == nil, "no core for this Mac")
        XCTAssertEqual(LibretroRunChoice.core(for: game), .xemuChihiro)
        XCTAssertNil(LibretroRunChoice.linkedCabinet(for: game))
        let linked = try XCTUnwrap(game.linkedVariant, "has the button for two")
        XCTAssertEqual(LibretroRunChoice.linkedCabinet(for: linked)?.art, "twin_racer")
    }

    func testTheLibraryLaunchesWhatWasPressedAndTheCabinetWhatGetInfoSays() throws {
        let game = GameDefinition.linkedCabinetFixture
        let linked = try XCTUnwrap(game.linkedVariant, "no core for this Mac")
        let fs = FakeFS()
        let launcher = RecordingLauncher()
        let choice = Choice()
        let library = GameLibrary(
            providers: [Provider(launcher: launcher)],
            favorites: FavoriteStore(paths: .fixture, fs: fs),
            infoOverrides: GameInfoOverridesStore(paths: .fixture, fs: fs),
            repository: JSONLibraryRepository(fileURL: AppPaths.fixture.legacyLibraryCache, fs: fs),
            fs: fs
        )
        let service = GameLaunchService(library: library, linkedPlay: choice)
        service.launch(game, lightGuns: false, context: .desktop)
        service.launch(linked, lightGuns: false, context: .desktop)
        service.launch(game, lightGuns: true, context: .cabinet)
        choice.isLinked = false
        service.launch(game, lightGuns: true, context: .cabinet)
        XCTAssertEqual(launcher.linked, [false, true, true, false])
    }

    func testEachWayToPlayKeepsItsOwnPlaceAndStates() {
        let game = GameDefinition.linkedCabinetFixture
        let linked = game.playedLinked()
        let folders = LibretroPlayerFolders(paths: .fixture)
        XCTAssertNotEqual(folders.stateFiles(for: game), folders.stateFiles(for: linked))
        let fs = FakeFS()
        fs.addFile("/states/linked")
        let store = SuspendedGameStore(paths: .fixture, fs: fs)
        store.setState(URL(fileURLWithPath: "/states/linked"), for: linked.savedPlaceID)
        XCTAssertNotNil(store.state(for: linked.savedPlaceID))
        XCTAssertNil(store.state(for: game.savedPlaceID))
    }

    func testOtherGamesAndEmulatorsHaveNoLink() {
        XCTAssertNil(LinkedCabinet.cabinet(for: .fixture(emulatorID: BackendID.libretro, launchName: "hotd", consoleKey: "arcade")))
        XCTAssertNil(LinkedCabinet.cabinet(for: .fixture(emulatorID: "mame", launchName: "timecrs2", consoleKey: "arcade")))
        XCTAssertNil(GameDefinition.fixture(emulatorID: BackendID.libretro, launchName: "hotd", consoleKey: "arcade").linkedVariant)
    }

    func testTheBillFollowsTheRegion() throws {
        func price(_ locale: String, _ choice: CoinPriceChoice = CoinPriceChoice()) -> CoinPrice {
            CoinPricing(locale: Locale(identifier: locale)).price(for: choice)
        }
        XCTAssertEqual(price("en_US").text, "25¢")
        XCTAssertEqual(price("en_GB").text, "20p")
        XCTAssertEqual(price("en_GB").total(of: 12), "£2.40")
        XCTAssertEqual(price("en_GB", CoinPriceChoice(amount: 1)).text, "£1")
        XCTAssertEqual(price("en_GB", CoinPriceChoice(currency: "USD")).text, "25¢")
        XCTAssertTrue(["¥100", "￥100"].contains(price("ja_JP").text))
        XCTAssertEqual(price("de_DE").text, "0,20\u{a0}€")
        XCTAssertNil(ArcadeBill(coins: 0, price: price("en_US")))
        let bill = try XCTUnwrap(ArcadeBill(coins: 8, price: price("en_US")))
        XCTAssertTrue(bill.title.contains("$2"))
        XCTAssertTrue(bill.details.contains("25¢"))
    }

    func testAPriceIsTakenWithACommaOrAPoint() throws {
        XCTAssertEqual(try PreferencesModel.coinPrice(" 0,5 ", currency: "EUR"), CoinPriceChoice(amount: Decimal(5) / 10, currency: "EUR"))
        XCTAssertEqual(try PreferencesModel.coinPrice("0.5", currency: nil).amount, Decimal(5) / 10)
        XCTAssertNil(try PreferencesModel.coinPrice("", currency: "JPY").amount)
        for text in ["0", "-1", "abc", "1.2.3", "1x"] {
            XCTAssertThrowsError(try PreferencesModel.coinPrice(text, currency: nil), text)
        }
    }

    func testOwnCoresComeFromTheirOwnPlace() {
        XCTAssertEqual(LibretroCoreStoreImpl.downloadURL(for: .namcoSystem23)?.host, "github.com")
        XCTAssertEqual(LibretroCoreStoreImpl.downloadURL(for: .mame)?.host, "buildbot.libretro.com")
    }
}
