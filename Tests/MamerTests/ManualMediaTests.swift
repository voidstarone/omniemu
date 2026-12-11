import XCTest
@testable import mamer

final class ManualMediaTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ManualMediaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func touch(_ relative: String) throws -> URL {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: Data())
        return url.standardizedFileURL
    }

    private func store() -> ManualMediaStore {
        ManualMediaStore(fileURL: root.appendingPathComponent("manual-games.json"))
    }

    private func disc(_ url: URL, isManual: Bool = false) -> GameDefinition {
        let name = url.deletingPathExtension().lastPathComponent
        return GameDefinition(
            shortName: name,
            title: DiscNaming.prettify(name),
            year: nil,
            publisher: nil,
            systemKey: "duckstation:psx",
            systemTitle: "PlayStation",
            emulatorID: "duckstation",
            mediaURL: url,
            consoleKey: "psx",
            consoleTitle: "PlayStation",
            isManual: isManual
        )
    }

    // MARK: - Store

    func testStorePersistsPerEmulatorWithoutDuplicates() throws {
        let item = ManualMedia(path: "/games/Tekken 3.chd", emulatorID: "duckstation")
        store().add([item, item, ManualMedia(path: "/games/x.iso", emulatorID: "pcsx2")])

        let reloaded = store()

        XCTAssertEqual(reloaded.media(for: "duckstation"), [item])
        XCTAssertTrue(reloaded.contains(path: item.path, emulatorID: "duckstation"))
        XCTAssertFalse(reloaded.contains(path: item.path, emulatorID: "pcsx2"))
        reloaded.remove(item)
        XCTAssertEqual(store().media(for: "duckstation"), [])
    }

    // MARK: - Scanner

    func testScannerAddsDroppedFilesOfItsEmulatorOnly() throws {
        let scannedDir = root.appendingPathComponent("roms")
        let scannedFile = try touch("roms/Tomb Raider (USA).chd")
        let dropped = try touch("elsewhere/Tomb Raider (Europe).chd")
        let otherEmulator = try touch("elsewhere/Other.chd")
        let wrongType = try touch("elsewhere/readme.txt")
        let manual = store()
        manual.add([
            ManualMedia(path: dropped.path, emulatorID: "duckstation"),
            ManualMedia(path: scannedFile.path, emulatorID: "duckstation"),
            ManualMedia(path: wrongType.path, emulatorID: "duckstation"),
            ManualMedia(path: root.appendingPathComponent("gone.chd").path, emulatorID: "duckstation"),
            ManualMedia(path: otherEmulator.path, emulatorID: "pcsx2"),
        ])
        let fs = DefaultFileSystem()
        let scanner = ManualMediaScanner(base: MediaScannerImpl(fs: fs), emulatorID: "duckstation", source: manual, fs: fs)

        let found = scanner.scan(
            directories: [MediaDirectoryConfig(path: scannedDir.path)],
            extensions: ["chd"],
            label: "test",
            directoryKind: "media"
        )

        XCTAssertEqual(
            found.map(\.url.lastPathComponent).sorted(),
            ["Tomb Raider (Europe).chd", "Tomb Raider (USA).chd"],
            "dropped file added once; scanned duplicate, wrong type, missing file and other emulator skipped"
        )
    }

    // MARK: - Listing

    func testDroppedCopyListsBesideTheGroupedOne() throws {
        let usa = try touch("roms/Tomb Raider (USA).chd")
        let europe = try touch("roms/Tomb Raider (Europe).chd")
        let dropped = try touch("elsewhere/Tomb Raider (USA).chd")

        let listed = GameGrouping.grouped([disc(usa), disc(europe), disc(dropped, isManual: true)])

        XCTAssertEqual(listed.count, 2)
        XCTAssertEqual(listed.filter(\.isManual).map(\.mediaURL), [dropped])
        XCTAssertNotEqual(listed[0].id, listed[1].id, "same set name, different ids")
    }

    func testDroppedDiscKeepsItsDiscMarker() throws {
        let disc2 = try touch("Final Fantasy VII (USA) (Disc 2).chd")

        let listed = GameGrouping.grouped([disc(disc2, isManual: true)])

        XCTAssertEqual(listed.first?.title, "Final Fantasy VII (Disc 2)")
    }

    func testManualFlagSurvivesTheLibraryCache() throws {
        let game = disc(try touch("x.chd"), isManual: true)

        let decoded = try JSONDecoder().decode(GameDefinition.self, from: JSONEncoder().encode(game))

        XCTAssertTrue(decoded.isManual)
        XCTAssertEqual(decoded.id, game.id)
    }

    // MARK: - Drop plan

    func testDropPlanBatchesByEmulatorsAndReportsTheRest() {
        let both = [ManualImportPlan.Emulator(id: "pcsx2", displayName: "PCSX2"),
                    ManualImportPlan.Emulator(id: "duckstation", displayName: "DuckStation")]
        let mame = [ManualImportPlan.Emulator(id: "mame", displayName: "MAME")]
        let urls = ["/a.iso", "/b.zip", "/c.iso", "/d.txt"].map { URL(fileURLWithPath: $0) }

        let plan = ManualImportPlan(urls: urls) { url in
            switch url.pathExtension {
            case "iso": return both
            case "zip": return mame
            default: return []
            }
        }

        XCTAssertEqual(plan.batches.map(\.urls.count), [2, 1])
        XCTAssertTrue(plan.batches[0].needsChoice)
        XCTAssertFalse(plan.batches[1].needsChoice)
        XCTAssertEqual(plan.unsupported.map(\.lastPathComponent), ["d.txt"])
    }

    func testImportRulesFollowTheBackend() {
        let iso = URL(fileURLWithPath: "/a.iso")
        XCTAssertTrue(EmulatorProviderFactory.canImport(iso, isDirectory: false, emulatorID: BackendID.pcsx2))
        XCTAssertTrue(EmulatorProviderFactory.canImport(iso, isDirectory: false, emulatorID: BackendID.duckStation))
        XCTAssertFalse(EmulatorProviderFactory.canImport(iso, isDirectory: false, emulatorID: BackendID.mame))
        XCTAssertTrue(EmulatorProviderFactory.canImport(URL(fileURLWithPath: "/BLUS30001"), isDirectory: true, emulatorID: BackendID.rpcs3))
        XCTAssertFalse(EmulatorProviderFactory.canImport(URL(fileURLWithPath: "/dir"), isDirectory: true, emulatorID: BackendID.pcsx2))
    }
}
