import Clocks
import PlayerControl
import XCTest
@testable import OmniEmu

@MainActor
final class TVLibraryTests: XCTestCase {
    private final class NoServer: TVServing {
        func start(answering answer: @escaping @MainActor (TVRequest) async -> TVResponse) {}
        func stop() {}
    }

    private final class NoPads: TVPadsAnswering {
        func answer(_ request: TVRequest, from key: String) async -> [[String]]? { [["asked", key]] }
        func stop() {}
    }

    private final class RecordingPlayer: TVPlaying {
        var state = TVPlayState.idle
        var running: TVRunningGame?
        private(set) var played: [String] = []
        func play(_ game: GameDefinition, on address: String) {
            played.append("\(game.title) on \(address)")
            state = .starting
        }
    }

    private final class NoPictures: TVPictureDrawing {
        private(set) var heights: [CGFloat] = []
        func cover(of game: GameDefinition, height: CGFloat, scale: CGFloat) async -> Data? {
            heights.append(height)
            return Data([1])
        }
        func card(of game: GameDefinition, scale: CGFloat) async -> Data? { nil }
        func backdrop(of game: GameDefinition, size: CGSize, scale: CGFloat) async -> Data? { nil }
    }

    private final class FakeBoxes: TVBoxDrawing {
        var shape: TVBoxShape?
        private(set) var asked: [String] = []
        func shape(of game: GameDefinition) async -> TVBoxShape? { shape }
        func side(_ side: TVBoxSide, of game: GameDefinition, height: CGFloat, scale: CGFloat) async -> Data? {
            asked.append("\(side) \(Int(height)) \(scale)")
            return shape == nil ? nil : Data([2])
        }
    }

    private final class FakeControls: PlayerControlsFinding {
        var player: PlayerControlling?
        func controls(ofProcess pid: Int32) -> PlayerControlling? { pid == 7 ? player : nil }
    }

    private final class FakeStates: SavedStateControlling, PlayerStatesFinding, PlayerTelling {
        var savedStates: [SavedState] = []
        var hasQuickState = true
        var canUseStates = true
        private(set) var loaded: [GameSave] = []
        private(set) var told: [HostMessage] = []
        /// How often the menu has to look until the state is there.
        var written: SavedState?
        func saveState() { written = SavedState(file: URL(fileURLWithPath: "/s/new.state"), date: Date(timeIntervalSinceReferenceDate: 9)) }
        func load(_ save: GameSave) { loaded.append(save) }
        func states(ofProcess pid: Int32) -> SavedStateControlling? { pid == 7 ? self : nil }
        func tell(_ message: HostMessage, toProcess pid: Int32) { if pid == 7 { told.append(message) } }
        func waited() { if let written { savedStates = [written] } }
    }

    private final class FakeLayouts: GunLayoutEditing {
        var layouts: [Int: GunLayout] = GunLayout.standards(ConsoleGunCatalog.moveKey)
        func gunLayouts(of gunKey: String, for game: GameDefinition?) -> [Int: GunLayout] { layouts }
        func setGunLayout(_ layout: GunLayout, of gunKey: String, slot: Int, for game: GameDefinition) { layouts[slot] = layout }
    }

    private final class FakePrompt: TVApprovalPrompting {
        var answer = true
        private(set) var codes: [String] = []
        func ask(code: String) async -> Bool {
            codes.append(code)
            return answer
        }
    }

    private static let key = "00270f" + String(repeating: "a", count: 26)
    private let suite = "TVLibraryTests"
    private lazy var defaults = UserDefaults(suiteName: suite)!
    private let prompt = FakePrompt()
    private let player = RecordingPlayer()
    private let pictures = NoPictures()
    private let boxes = FakeBoxes()
    private let states = FakeStates()
    private let layouts = FakeLayouts()
    private let controls = FakeControls()
    private let settings: [TVGameSettingMaking] = [TVPictureSetting(), TVPerformanceSetting(), TVControllerSettings(), TVForceFeedbackSetting()]

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func game(_ title: String, console: String = "ps2", isLightGun: Bool = false) -> GameDefinition {
        GameDefinition(
            shortName: title, title: title, year: "2001", publisher: nil, systemKey: "libretro:\(console)", systemTitle: console,
            emulatorID: "libretro", mediaURL: URL(fileURLWithPath: "/\(title)"), consoleKey: console, consoleTitle: console,
            isLightGun: isLightGun
        )
    }

    private func service(_ games: [GameDefinition]) -> TVLibraryService {
        TVLibraryService(
            server: NoServer(), approval: TVApprovalImpl(defaults: defaults, prompt: prompt),
            source: .init(games: { games }, lastPlayed: { [:] }, summary: { _ in "Two\nlines" }, continuesSavedPlace: { _ in true }),
            pictures: pictures, boxes: boxes, player: player,
            menu: TVGameMenuImpl(playing: player, states: states, player: states, layouts: layouts, controls: controls, settings: settings, sleep: { _ in self.states.waited() }),
            pads: NoPads()
        )
    }

    private func request(_ line: String, key: String? = key) throws -> TVRequest {
        let head = "\(line) HTTP/1.1\r\n" + (key.map { "X-OmniEmu-Key: \($0)\r\n" } ?? "") + "\r\n"
        return try XCTUnwrap(TVRequest(head: Data(head.utf8), sender: "10.0.0.5"))
    }

    private func approve(_ service: TVLibraryService) async throws {
        _ = await service.answer(try request("POST /pair"))
        for _ in 0 ..< 100 where await service.answer(try request("GET /status")).status != .ok { await Task.yield() }
    }

    func testARequestIsReadOnceItsHeadIsComplete() throws {
        XCTAssertNil(TVRequest(head: Data("GET /a HTTP/1.1\r\n".utf8), sender: ""))
        XCTAssertNil(TVRequest(head: Data("nonsense\r\n\r\n".utf8), sender: ""))
        let request = try request("GET /cover/ab?height=170")
        XCTAssertEqual(request.path, ["cover", "ab"])
        XCTAssertEqual(request.query, ["height": "170"])
        XCTAssertEqual(request.key, Self.key)
    }

    func testAStrangerGetsNothingUntilTheUserAllowsIt() async throws {
        let service = service([game("Time Crisis 2")])
        let without = await service.answer(try request("GET /library", key: nil))
        XCTAssertEqual(without.status, .needsApproval)
        let before = await service.answer(try request("GET /library"))
        XCTAssertEqual(before, TVResponse(status: .needsApproval))
        XCTAssertEqual(prompt.codes, [], "only asking to pair asks the user")
        try await approve(service)
        XCTAssertEqual(prompt.codes, ["9999"])
        let after = await service.answer(try request("GET /library"))
        XCTAssertEqual(after.status, .ok)
        let other = await service.answer(try request("GET /library", key: String(repeating: "b", count: 32)))
        XCTAssertEqual(other.status, .needsApproval)
        XCTAssertFalse(defaults.dictionaryRepresentation().description.contains(Self.key))
    }

    func testARefusalIsNotAskedAgain() async throws {
        prompt.answer = false
        let service = service([])
        for _ in 0 ..< 5 {
            _ = await service.answer(try request("POST /pair"))
            for _ in 0 ..< 20 { await Task.yield() }
        }
        let status = await service.answer(try request("GET /status")).status
        XCTAssertEqual(status, .refused)
        XCTAssertEqual(prompt.codes.count, 1)
    }

    func testShelvesAreWrittenALinePerGame() {
        let crisis = game("Time\tCrisis 2", isLightGun: true)
        let library = TVLibrary(games: [crisis], lastPlayed: [crisis.id: Date(timeIntervalSince1970: 0)])
        let token = TVLibrary.token(of: crisis.id)
        XCTAssertEqual(token.count, 16)
        XCTAssertEqual(TVLines.text(library.lines).components(separatedBy: "\n"), [
            "omniemu\t1", "shelf\trecent\tContinue Playing", "game\t\(token)\tg\tTime Crisis 2\t2001",
            "shelf\tcovers\tps2", "game\t\(token)\tg\tTime Crisis 2\t2001", "",
        ])
        let later = TVLibrary(games: [crisis], lastPlayed: [crisis.id: Date(timeIntervalSince1970: 9)])
        XCTAssertNotEqual(library.revision, later.revision)
    }

    func testAGameIsPlayedOnTheTVThatAsks() async throws {
        let crisis = game("Time Crisis 2")
        let service = service([crisis])
        try await approve(service)
        let token = TVLibrary.token(of: crisis.id)
        let answer = await service.answer(try request("POST /play/\(token)"))
        XCTAssertEqual(answer, .lines([["play", "starting"]]))
        XCTAssertEqual(player.played, ["Time Crisis 2 on 10.0.0.5"])
        let unknown = await service.answer(try request("POST /play/0000"))
        XCTAssertEqual(unknown.status, .notFound)
        let page = await service.answer(try request("GET /game/\(token)"))
        XCTAssertTrue(String(decoding: page.body, as: UTF8.self).hasSuffix("summary\tTwo lines\n"))
    }

    func testOnlyAnAllowedTVHearsOfThePads() async throws {
        let service = service([])
        let before = await service.answer(try request("GET /pads"))
        XCTAssertEqual(before.status, .needsApproval)
        try await approve(service)
        let after = await service.answer(try request("GET /pads"))
        XCTAssertEqual(after, .lines([["asked", Self.key]]))
    }

    func testSizesStayWithinReason() async throws {
        let crisis = game("Time Crisis 2")
        let service = service([crisis])
        try await approve(service)
        for height in ["99999", "nan", "170"] {
            _ = await service.answer(try request("GET /cover/\(TVLibrary.token(of: crisis.id))?height=\(height)"))
        }
        XCTAssertEqual(pictures.heights, [1080, 40, 170])
    }

    func testABoxIsAskedForSideBySide() async throws {
        let ico = game("Ico")
        let service = service([ico])
        try await approve(service)
        let token = TVLibrary.token(of: ico.id)
        let flat = await service.answer(try request("GET /box/\(token)"))
        XCTAssertEqual(flat.status, .notFound, "never came in a box")
        boxes.shape = TVBoxShape(width: 0.7, depth: 0.079, cornerRadius: 0, shade: 0.45)
        let shape = await service.answer(try request("GET /box/\(token)"))
        XCTAssertEqual(shape, .lines([["box", "0.7000", "0.0790", "0.0000", "0.4500"]]))
        let spine = await service.answer(try request("GET /box/\(token)/spine?height=550&scale=1.75"))
        XCTAssertEqual(spine, TVResponse(status: .ok, type: "image/png", body: Data([2])))
        let unknown = await service.answer(try request("GET /box/\(token)/inside?height=550"))
        XCTAssertEqual(unknown.status, .notFound)
        XCTAssertEqual(boxes.asked, ["spine 550 1.75"])
    }

    func testTheMacAnswersTheCallOfATV() throws {
        let port: UInt16 = 48_912, mac = TVMac(id: "AB-1", name: "Den")
        let beacon = TVBeaconImpl(mac: mac, port: port)
        beacon.start()
        defer { beacon.stop() }
        let tv = socket(AF_INET, SOCK_DGRAM, 0)
        defer { close(tv) }
        var patience = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(tv, SOL_SOCKET, SO_RCVTIMEO, &patience, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        for question in ["nonsense", "OmniEmu?"] {
            withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(tv, question, question.utf8.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        var answer = [UInt8](repeating: 0, count: 256)
        let size = recv(tv, &answer, answer.count, 0)
        XCTAssertEqual(String(decoding: answer.prefix(max(size, 0)), as: UTF8.self), mac.announcement)
    }

    func testAMacKeepsItsID() {
        let mac = TVMac(defaults: defaults, name: TVMacName(computer: "Den\tMac", owner: "Ann", chip: nil))
        XCTAssertEqual(mac.id, TVMac(defaults: defaults, name: TVMacName(computer: "Other", owner: "", chip: nil)).id)
        XCTAssertEqual(mac.announcement, "OmniEmu!\t1\t\(mac.id)\tDen Mac\n")
    }

    func testMacsWithoutANameOfTheirOwnAreToldApart() {
        func name(_ computer: String?, owner: String = "Ann Lee", chip: String? = "Apple M5 Max") -> String {
            TVMacName(computer: computer, owner: owner, chip: chip).text
        }
        XCTAssertEqual(name("MacBook Pro"), "Ann Lee · MacBook Pro (M5 Max)")
        XCTAssertEqual(name("MacBook Pro (2)", owner: "Bo"), "Bo · MacBook Pro (M5 Max)")
        XCTAssertEqual(name("Mac mini", owner: "", chip: nil), "Mac mini")
        XCTAssertEqual(name(nil), "Ann Lee · Mac (M5 Max)")
        XCTAssertEqual(name("Arcade"), "Arcade", "a name somebody chose stays")
        XCTAssertEqual(name("Ann’s MacBook Pro (2)"), "Ann’s MacBook Pro (2)")
    }

    // MARK: - The menu over a game

    private func text(_ line: String, _ service: TVLibraryService) async throws -> [String] {
        let answer = await service.answer(try request(line))
        guard answer.status == .ok else { return [] }
        return String(decoding: answer.body, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    func testTheMenuSavesAndLoads() async throws {
        let service = service([])
        try await approve(service)
        var lines = try await text("GET /menu", service)
        XCTAssertEqual(lines, [], "nothing plays")
        player.running = TVRunningGame(game: game("Ico"), pid: 7)
        lines = try await text("GET /menu", service)
        XCTAssertEqual(lines.map { $0.split(separator: "\t").first }, ["states", "state"], "no guns in this game")
        lines = try await text("POST /menu/save", service)
        XCTAssertEqual(lines.first, "said\tState Saved")
        let token = try XCTUnwrap(lines.first { $0.hasPrefix("state\t") }?.split(separator: "\t")[1])
        _ = try await text("POST /menu/load/\(token)", service)
        _ = try await text("POST /menu/load/quick", service)
        lines = try await text("POST /menu/load/other", service)
        XCTAssertEqual(lines, [])
        XCTAssertEqual(states.loaded, [.kept(states.savedStates[0]), .quick])
        states.canUseStates = false
        lines = try await text("GET /menu", service)
        XCTAssertEqual(lines, ["states\tnone"])
        lines = try await text("POST /menu/save", service)
        XCTAssertEqual(lines, [])
    }

    func testAStateThatIsNeverWrittenIsNotSaved() async throws {
        let service = service([])
        try await approve(service)
        player.running = TVRunningGame(game: game("Ico"), pid: 7)
        states.savedStates = [SavedState(file: URL(fileURLWithPath: "/s/old.state"), date: .distantPast)]
        let never = TVGameMenuImpl(playing: player, states: states, player: states, layouts: layouts, controls: controls, settings: settings, sleep: { _ in })
        let lines = await never.answer(try request("POST /menu/save"))
        XCTAssertNotEqual(lines?.first, ["said", "State Saved"])
    }

    func testTheMenuChangesAGunsButtonsWhileTheGameRuns() async throws {
        let service = service([])
        try await approve(service)
        player.running = TVRunningGame(game: game("Razing Storm", console: "ps3", isLightGun: true), pid: 7)
        var lines = try await text("GET /menu", service)
        XCTAssertTrue(lines.contains { $0.hasPrefix("gun\t2\tbutton_cross\tCross\t") })
        lines = try await text("POST /menu/gun/2/button_cross?button=1", service)
        XCTAssertFalse(lines.isEmpty)
        XCTAssertEqual(layouts.layouts[2]?.buttons(for: "button_cross"), [.faceEast])
        XCTAssertEqual(layouts.layouts[2]?.buttons(for: "button_move"), [], "one button does one thing")
        XCTAssertEqual(layouts.layouts[1], .standard(ConsoleGunCatalog.moveKey), "the other player's gun")
        guard case .gunButtons(let texts)? = states.told.last else { return XCTFail("the game was not told") }
        XCTAssertTrue(texts.contains("2:b=1"))
        _ = try await text("POST /menu/gun/2/button_cross", service)
        XCTAssertEqual(layouts.layouts[2]?.buttons(for: "button_cross"), GunLayout.standard(ConsoleGunCatalog.moveKey).buttons(for: "button_cross"))
        for bad in ["9/button_cross?button=1", "2/nothing?button=1", "2/button_cross?button=99"] {
            lines = try await text("POST /menu/gun/\(bad)", service)
            XCTAssertEqual(lines, [], bad)
        }
    }

    func testTheMenuChangesThePicture() async throws {
        let service = service([])
        try await approve(service)
        player.running = TVRunningGame(game: game("Ico"), pid: 7)
        var sent: [HostMessage] = []
        controls.player = RemotePlayer(PlayerDescription(
            title: "", usesGuns: false, isLinked: false, filters: [.pixels, .crt], filter: .pixels, volume: 1
        )) { sent.append($0) }
        var lines = try await text("GET /menu", service)
        XCTAssertTrue(lines.contains("setting\tpicture\tPicture\tSharp Pixels"), "\(lines)")
        XCTAssertTrue(lines.contains("choice\tpicture\tcrt\tCRT\t0"))
        XCTAssertFalse(lines.contains { $0.hasPrefix("setting\tforce") }, "no motor in this game")
        lines = try await text("POST /menu/set/picture/crt", service)
        XCTAssertTrue(lines.contains("choice\tpicture\tcrt\tCRT\t1"))
        XCTAssertEqual(sent, [.filter(.crt)])
        for bad in ["picture/curvedCRT", "sound/crt"] {
            lines = try await text("POST /menu/set/\(bad)", service)
            XCTAssertEqual(lines, [], bad)
        }
    }

    func testTheMenuTradesLooksForSpeed() throws {
        var sent: [HostMessage] = []
        func setting(_ effect: PerformanceTuning.Effect, _ presets: [PerformancePreset]) -> TVGameSetting? {
            let remote = RemotePlayer(PlayerDescription(
                title: "", usesGuns: false, isLinked: false, filters: [.pixels], filter: .pixels, volume: 1,
                performance: PerformanceChoice(preset: .balanced, presets: presets, effect: effect)
            )) { sent.append($0) }
            let setting = TVPerformanceSetting().settings(of: remote).first
            setting?.choices.first?.choose()
            return setting
        }
        let atOnce = try XCTUnwrap(setting(.atOnce, PerformancePreset.allCases))
        XCTAssertEqual(atOnce.title, "Performance")
        XCTAssertEqual(atOnce.value, "Balanced")
        XCTAssertEqual(atOnce.choices.map(\.title), ["Best Performance", "Balanced", "Best Quality"])
        XCTAssertEqual(sent, [.performance(.performance)])
        let later = try XCTUnwrap(setting(.atNextStart, [.balanced, .quality]))
        XCTAssertEqual(later.title, "Performance – Changes the next time you start the game")
        XCTAssertNil(setting(.atOnce, [.balanced]), "nothing to choose")
    }

    func testTheMenuGivesPlayersTheirPadsButNoKeyboard() throws {
        let first = GamepadID(kind: "dualSense", number: 1), second = GamepadID(kind: "dualSense", number: 2)
        var sent: [HostMessage] = []
        let remote = RemotePlayer(gameDescription()) { sent.append($0) }
        remote.devices = PlayerDevices(
            players: [.init(number: 1, gamepad: first, usesKeyboard: true), .init(number: 2, choice: .gamepad(second), gamepad: second), .init(number: 3)],
            gamepads: [.init(id: first, name: "DualSense"), .init(id: second, name: "DualSense")]
        )
        let settings = TVControllerSettings().settings(of: remote)
        XCTAssertEqual(settings.map(\.id), ["player1", "player2"], "nobody is there for the third")
        XCTAssertEqual(settings.map(\.value), ["Automatic (DualSense 1)", "DualSense 2"])
        XCTAssertEqual(settings[0].choices.map(\.token), ["automatic", "dualSense-1", "dualSense-2", "none"])
        XCTAssertEqual(settings.map(\.chosen), ["automatic", "dualSense-2"])
        try XCTUnwrap(settings[0].choices.last).choose()
        XCTAssertEqual(sent, [.assign(InputDevice.none, player: 1)])
    }

    func testTheTVChoosesWhichScreensItShows() throws {
        var game = gameDescription()
        XCTAssertTrue(TVScreensSetting().settings(of: RemotePlayer(game) { _ in }).isEmpty, "a console with one")
        game.screens = ScreenControl.doubleScreen.choice(kept: nil, onTV: true)
        var sent: [HostMessage] = []
        let remote = RemotePlayer(game) { sent.append($0) }
        let setting = try XCTUnwrap(TVScreensSetting().settings(of: remote).first)
        XCTAssertEqual(setting.chosen, "sideBySide")
        try XCTUnwrap(setting.choices.first { $0.token == "apart" }).choose()
        XCTAssertEqual(sent, [.screens(.apart)])
        XCTAssertEqual(remote.screens?.screens, .apart)
    }

    func testAGameOnTheTVHasStatesAndDevices() {
        final class Window: PlayerWindowShowing {
            let isInFront = false
            var onFrontChange: (() -> Void)?
            var onQuit: (() -> Void)?
            let player: RemotePlayer
            var states: SavedStateControlling { player }
            var controls: PlayerControlling { player }
            var macView: MacViewChoosing? { player }
            let overlayHost: (any GameOverlayHostWindow)? = nil
            var onOverlayHostChange: (() -> Void)?
            init(_ player: RemotePlayer) { self.player = player }
            func receive(_ report: PlayerReport) {
                if case .devices(let devices) = report { player.devices = devices }
            }
            func show() {}
            func close() {}
        }
        final class Connection: PlayerConnecting {
            var sent: [HostMessage] = []
            var report: (@MainActor (PlayerReport) -> Void)?
            func send(_ message: HostMessage) { sent.append(message) }
            func listen(_ onReport: @escaping @MainActor (PlayerReport) -> Void) { report = onReport }
        }
        let connection = Connection()
        let windows = PlayerWindowsImpl(
            makeWindow: { Window(RemotePlayer($0, send: $2)) },
            forceQuit: { _ in }, clock: DateClockImpl()
        )
        windows.isOnTV = true
        windows.gameStarted(pid: 7, connection: connection)
        connection.report?(.started(gameDescription()))
        connection.report?(.states([], hasQuickState: true))
        XCTAssertEqual(windows.states(ofProcess: 7)?.hasQuickState, true)
        connection.report?(.devices(PlayerDevices(players: [.init(number: 1)])))
        XCTAssertEqual(windows.controls(ofProcess: 7)?.devices.players.count, 1)
        windows.states(ofProcess: 7)?.saveState()
        windows.tell(.reset, toProcess: 6)
        XCTAssertEqual(connection.sent, [.keepState])
        XCTAssertNil(windows.overlayPlace(forGame: 7))
    }

    private func gameDescription() -> PlayerDescription {
        PlayerDescription(title: "", usesGuns: false, isLinked: false, filters: [], filter: .pixels, volume: 1)
    }
}
