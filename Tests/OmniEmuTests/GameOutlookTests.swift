import XCTest
@testable import OmniEmu

@MainActor
final class GameOutlookTests: XCTestCase {
    private let m1 = MacChip(name: "Apple M1")
    private let tables = URL(fileURLWithPath: "/tables", isDirectory: true)

    private func reader(_ lists: [String: String] = [:], chip: MacChip? = nil) -> GameOutlookReaderImpl {
        let fs = FakeFS()
        for (id, text) in lists {
            try? fs.writeData(Data(text.utf8), to: tables.appendingPathComponent("compatibility-\(id).tsv", isDirectory: false), options: [])
        }
        return GameOutlookReaderImpl(chip: chip ?? m1, files: fs) { [tables] in
            tables.appendingPathComponent("\($0.resource).tsv", isDirectory: false)
        }
    }

    private func game(
        _ title: String, console: String, serial: String? = nil, set: String? = nil, emulator: String = BackendID.libretro
    ) -> GameDefinition {
        .fixture(
            shortName: "\(console)/\(set ?? title)", title: title, emulatorID: emulator, mediaPath: "/games/\(set ?? title).zip",
            serial: serial, launchName: set, consoleKey: console
        )
    }

    // MARK: - Finding a game in a list

    func testASerialCountsMoreThanTheTitle() async {
        let reader = reader(["pcsx2": "SLUS-20001\tBlack\t2\nSLES-50001\tBlack\t5\nSLPM-60001\tBlack\t5\n"])
        let rated = await reader.outlook(for: game("Black", console: "ps2", serial: "SLUS20001"))
        XCTAssertEqual(rated?.level, .menus)
        let other = await reader.outlook(for: game("Black (Europe)", console: "ps2", serial: "SLUS-29999"))
        XCTAssertEqual(other?.level, .perfect, "as most releases of the title")
        XCTAssertEqual(other?.isRated, true)
    }

    func testEquallyCommonRatingsPromiseTheWorse() async {
        let found = await reader(["pcsx2": "SLUS-1\tBlack\t5\nSLES-1\tBlack\t3\n"]).outlook(for: game("Black", console: "ps2"))
        XCTAssertEqual(found?.level, .flawed)
    }

    func testArcadeGamesAreFoundBySetName() async {
        let reader = reader(["mame": "hotd\t\t1\nmslug\t\t5\n"])
        let arcade = await reader.outlook(for: game("The House of the Dead", console: "arcade", set: "hotd"))
        XCTAssertEqual(arcade?.level, .broken)
        XCTAssertEqual(arcade?.speed, .varied)
    }

    func testPartOfTheFileTypeInATitleDoesNotHideTheGame() async {
        let found = await reader(["xemu": "4D53000D\tHalo: Combat Evolved\t4\n"])
            .outlook(for: game("Halo - Combat Evolved .xiso", console: "xbox"))
        XCTAssertEqual(found?.isRated, true)
    }

    func testTheDiscsOfAGameAreTheGameButItsDemoIsNot() async {
        let reader = reader(["pcsx2": "SLUS-1\tDevil May Cry 2 [Disc 1 of 2]\t4\nSLUS-2\tBlack [Demo]\t2\n"])
        let discs = await reader.outlook(for: game("Devil May Cry 2", console: "ps2"))
        XCTAssertEqual(discs?.isRated, true)
        let demo = await reader.outlook(for: game("Black", console: "ps2"))
        XCTAssertEqual(demo?.isRated, false)
    }

    func testAnUnknownGameIsExpectedToBeLikeItsCore() async {
        let found = await reader().outlook(for: game("Black", console: "ps2"))
        XCTAssertEqual(found?.isRated, false)
        XCTAssertEqual(found?.level, .playable)
        XCTAssertEqual(found?.summary, "Should run well · Mostly full speed")
    }

    func testBrokenLinesAreLeftOut() {
        let table = CompatibilityTable(text: "garbage\n\t\t5\nA\tOne\t9\nB\tTwo\tx\n")
        XCTAssertNil(table.level(of: game("One", console: "ps2", serial: "A")))
    }

    // MARK: - Which core

    func testOtherEmulatorsSaySoThemselves() async {
        let found = await reader().outlook(for: game("Black", console: "ps2", emulator: BackendID.pcsx2))
        XCTAssertNil(found)
    }

    /// MAME's rating says nothing of a game that our own core runs instead.
    func testAGameOnACoreOfOursIsNotRatedByMAME() async {
        let found = await reader(["mame": "outr2\t\t1\n"]).outlook(for: game("OutRun 2", console: "arcade", set: "outr2"))
        XCTAssertEqual(found?.coreName, LibretroCoreID.xemuChihiro.displayName)
        XCTAssertEqual(found?.isRated, false)
    }

    func testEveryBuiltInCoreHasAnExpectation() {
        for system in LibretroSystem.all { XCTAssertNotNil(system.core.expectation, system.core.name) }
    }

    // MARK: - Speed

    func testLargerAndNewerChipsAreStronger() {
        XCTAssertEqual(["Apple M1", "Apple M1 Max", "Apple M5", "Apple M10 Pro", "Intel(R) Core(TM) i7"].map { MacChip(name: $0).strength }, [1, 2, 5, 11, 0])
        XCTAssertEqual(MacChip(name: nil).strength, 0)
        XCTAssertEqual(MacChip(name: "Apple M3").speed(for: .heavy), .full)
        XCTAssertEqual(m1.speed(for: .light), .full)
        XCTAssertEqual(m1.speed(for: .extreme), .slow)
    }

    func testTheSpeedOfAGameThatDoesNotStartIsLeftOut() async {
        let found = await reader(["rpcs3": "BLUS1\t\t2\n"]).outlook(for: game("Doom", console: "ps3", serial: "BLUS-1"))
        XCTAssertEqual(found?.summary, "Stops before the game starts")
        XCTAssertEqual(found?.explanation.contains("speed"), false)
    }

    // MARK: - Get Info

    func testGetInfoShowsItForTheBuiltInPlayerOnly() async throws {
        let fs = FakeFS()
        let panel = GameInfoPanelController(
            overrides: GameInfoOverridesStore(paths: .fixture, fs: fs), metadataEditor: NoMetadataEditing(),
            gameMappings: MAMEGameMappingStore(paths: .fixture, fs: fs), fileRevealer: NoRevealing(),
            systemMappingsProvider: { MAMEMappingConfig() }, isRemote: { _ in false }, links: RecordingLinks(), files: fs,
            outlook: reader(["pcsx2": "SLUS-1\tBlack\t4\n"])
        )
        defer { panel.window?.close() }
        XCTAssertEqual(panel.outlookRows.count, 2)
        panel.present(game: game("Black", console: "ps2"))
        for _ in 0 ..< 200 where panel.outlookRows.contains(where: \.isHidden) { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(panel.outlookRows.contains(where: \.isHidden))
        XCTAssertEqual(panel.outlookLabel.stringValue, "Playable · Mostly full speed")
        panel.present(game: game("Black", console: "ps2", emulator: BackendID.pcsx2))
        XCTAssertTrue(panel.outlookRows.allSatisfy(\.isHidden))
    }

    private struct NoRevealing: FileRevealing {
        func reveal(_ url: URL) {}
    }

    // MARK: - The bundled lists

    func testEveryListIsBundledAndReadable() throws {
        for list in Set(LibretroSystem.all.compactMap { $0.core.expectation?.list }) {
            let url = try XCTUnwrap(Bundle.main.url(forResource: list.resource, withExtension: "tsv"), list.id)
            let lines = String(decoding: try RealDisk.files.readData(from: url), as: UTF8.self).split(separator: "\n")
            XCTAssertGreaterThan(lines.count, 500, list.id)
            for line in lines {
                let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                XCTAssertEqual(fields.count, 3, "\(list.id): \(line)")
                XCTAssertNotNil(Int(fields[2]).flatMap(CompatibilityLevel.init), "\(list.id): \(line)")
            }
        }
    }
}
