import SwiftUI
import XCTest
@testable import OmniEmu

/// What Home's shelves ask for before a console's games can be played.
@MainActor
final class HomeSetupTests: XCTestCase {
    private let psx = ConsoleCatalog.Console(key: "psx", title: "PlayStation")
    private let nes = ConsoleCatalog.Console(key: "nes", title: "NES")
    private let setup = FakeConsoleSetup()

    private func game(in emulator: String) -> GameDefinition {
        .fixture(shortName: "croc", title: "Croc", emulatorID: emulator, consoleKey: "psx", consoleTitle: "PlayStation")
    }

    private func prompts() -> ConsoleSetupPrompts { ConsoleSetupPrompts(setup: setup, icons: NoConsoleIcons()) }

    func testEmptyConsolesGetShelvesAfterThoseWithGames() {
        let shelves = HomeShelf.shelves(for: [game(in: "duckstation")], lastPlayed: [:], emptyConsoles: [psx, nes])
        XCTAssertEqual(shelves.map(\.title), ["PlayStation", "NES"])
        XCTAssertEqual(shelves.map(\.games.count), [1, 0])
    }

    func testAsksForTheCoreAndTheBIOSUntilTheyAreThere() async throws {
        for games in [[], [game(in: BackendID.libretro)]] {
            setup.state = .missing
            setup.hasBIOS = false
            let prompts = prompts()
            let shelf = try XCTUnwrap(HomeShelf.shelves(for: games, lastPlayed: [:], emptyConsoles: [psx]).first)
            await prompts.lookUp(shelf)
            XCTAssertEqual(prompts.steps(for: shelf).count, 2)
            XCTAssertNotNil(prompts.steps(for: shelf).last?.well)

            setup.state = .installed
            let revision = prompts.revision
            setup.changed()
            XCTAssertGreaterThan(prompts.revision, revision, "the shelves look again")
            await prompts.lookUp(shelf)
            XCTAssertEqual(prompts.steps(for: shelf).count, 1)
            setup.hasBIOS = true
            await prompts.lookUp(shelf)
            XCTAssertEqual(prompts.steps(for: shelf), [])
        }
    }

    func testGamesOfAnotherEmulatorNeedNoCore() async throws {
        let prompts = prompts()
        let shelf = try XCTUnwrap(HomeShelf.shelves(for: [game(in: "duckstation")], lastPlayed: [:]).first)
        await prompts.lookUp(shelf)
        XCTAssertEqual(prompts.steps(for: shelf), [])
    }

    func testOnlyConsoleFiltersKeepEmptyShelves() {
        XCTAssertTrue(FilterState.all.admitsEmpty(consoleKey: "psx"))
        XCTAssertTrue(FilterState(consoles: ["psx"]).admitsEmpty(consoleKey: "psx"))
        XCTAssertFalse(FilterState(consoles: ["psx"]).admitsEmpty(consoleKey: "nes"))
        XCTAssertFalse(FilterState(search: "croc").admitsEmpty(consoleKey: "psx"))
        XCTAssertFalse(FilterState(favoritesOnly: true).admitsEmpty(consoleKey: "psx"))
    }

    private func views<View: NSView>(_ type: View.Type, in view: NSView) -> [View] {
        ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }

    func testTheCardsStandBeforeTheGamesAndTakeFiles() async throws {
        let model = HomeModel.fixture(setup: setup)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: HomeView(model: model))
        model.show([game(in: BackendID.libretro)], emptyConsoles: [nes])
        window.orderBack(nil)
        let content = try XCTUnwrap(window.contentView)
        for _ in 0 ..< 100 where views(FileDropView.self, in: content).count < 2 {
            try await Task.sleep(for: .milliseconds(20))
            content.layoutSubtreeIfNeeded()
        }
        // The BIOS of the PlayStation, the games of the NES.
        let wells = views(FileDropView.self, in: content)
        XCTAssertEqual(wells.count, 2)
        let file = URL(fileURLWithPath: "/mine/scph5501.bin", isDirectory: false)
        XCTAssertEqual(wells.map { $0.onDrop([file]) }.filter { $0 }.count, 1, "nothing imports games here")
        XCTAssertEqual(setup.added, [file])
    }
}
