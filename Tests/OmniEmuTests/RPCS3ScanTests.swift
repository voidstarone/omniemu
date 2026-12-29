import XCTest
@testable import OmniEmu

/// RPCS3 scanning against a real directory tree shaped like the media
/// folders it meets: per-game folders, archives unpacked a few levels
/// deep, AppleDouble litter, and RPCS3's own dev_hdd0.
@MainActor
final class RPCS3ScanTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = RealDisk.files.temporaryDirectory
            .appendingPathComponent("RPCS3ScanTests-\(UUID().uuidString)", isDirectory: true)
        try RealDisk.files.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? RealDisk.files.removeItem(at: root)
    }

    private var media: URL { root.appendingPathComponent("ps3", isDirectory: true) }
    private var rpcs3: URL { root.appendingPathComponent("rpcs3", isDirectory: true) }

    @discardableResult
    private func write(_ relative: String, in base: URL? = nil, _ data: Data = Data()) throws -> URL {
        let url = (base ?? media).appendingPathComponent(relative)
        try RealDisk.files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try RealDisk.files.writeData(data, to: url, options: [])
        return url
    }

    private func gameFolder(_ relative: String, in base: URL? = nil, sfo: Data, disc: Bool = true) throws {
        let prefix = disc ? "\(relative)/PS3_GAME" : relative
        try write("\(prefix)/PARAM.SFO", in: base, sfo)
        try write("\(prefix)/USRDIR/EBOOT.BIN", in: base)
    }

    private func loadGames() async -> [GameDefinition] {
        let dataDirectory = RPCS3DataDirectory(root: rpcs3, logFile: root.appendingPathComponent("RPCS3.log"))
        let provider = RPCS3Provider(
            config: EmulatorConfig(
                id: BackendID.rpcs3,
                displayName: "RPCS3",
                executable: "/nonexistent/rpcs3",
                mediaDirectories: [MediaDirectoryConfig(path: media.path)]
            ),
            scanner: PS3GameScannerImpl(
                label: "RPCS3", mediaScanner: MediaScannerImpl(fs: RealDisk.files),
                discFiles: ISO9660FileReaderImpl(), fs: RealDisk.files
            ),
            dataDirectory: dataDirectory,
            gunConfigWriter: RPCS3GunConfigWriter(dataDirectory: dataDirectory, fileSystem: RealDisk.files),
            padProfiles: RPCS3PadProfiles(dataDirectory: dataDirectory, fileSystem: RealDisk.files),
            wheelWriter: RPCS3WheelConfigWriter(dataDirectory: dataDirectory, fileSystem: RealDisk.files),
            packageInstaller: NoPackageInstaller(),
            wiiRemotes: NoWiiRemotes(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )
        return await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }
    }

    func testListsNestedDiscsAndGameFoldersAndInstalledGamesOnly() async throws {
        // Disc images one and two levels down, with AppleDouble litter.
        try write("Heavenly Sword (USA)/Heavenly Sword (USA).iso")
        try write("Heavenly Sword (USA)/._Heavenly Sword (USA).iso")
        try write("._Heavenly Sword (USA)")
        try write("Top Level [NPEB00849].iso")
        try write("archive/Journey (USA)/Journey Collector's Edition (USA).iso")
        try write(".____padding_file/Hidden.iso")
        try write("a/b/c/d/Too Deep.iso")
        // An unpacked archive: game folder three levels down, beside manual
        // scans and DLC packages that are not games.
        try gameFolder(
            "resistance-7z/Resistance Fall of Man (PS3)/[BCES-00001]-Resistance Fall of Man",
            sfo: ParamSFOBuilder.game(title: "Resistance: Fall of Man™", titleID: "BCES00001")
        )
        try write("resistance-7z/Resistance Fall of Man (PS3)/Manual [BCES-00001]/Page1.jpg")
        try write("resistance-7z/Resistance Fall of Man (PS3)/DLC/abc.pkg", PS3PackageBytes.header(contentID: "EP9000-BCES00001_00-RFOMMAPPACK00001", contentType: 4))
        // A game folder whose data holds *.pkg archives and an .iso that
        // must never be found: game folders are not walked into.
        try gameFolder("Time Crisis - Razing Storm (Europe)", sfo: ParamSFOBuilder.build([
            .init(key: "CATEGORY", value: "DG", maxLength: 4),
            .init(key: "LICENSE", value: String(repeating: "Computer Entertainment System or authorize ", count: 8), maxLength: 0x200),
            .init(key: "TITLE", value: "Time Crisis: Razing Storm", maxLength: 0x80),
            .init(key: "TITLE_ID", value: "BLES00999", maxLength: 0x10),
        ]))
        try write("Time Crisis - Razing Storm (Europe)/PS3_GAME/USRDIR/game1/BootPack/data.pkg")
        try write("Time Crisis - Razing Storm (Europe)/PS3_GAME/USRDIR/movie.iso")

        // RPCS3's dev_hdd0: a PSN game lists; a disc game's update data,
        // DLC data without an EBOOT, and the lock folder do not.
        let installed = rpcs3.appendingPathComponent("dev_hdd0/game")
        try gameFolder("NPUB30394", in: installed, sfo: ParamSFOBuilder.game(title: "Beyond Good & Evil HD", titleID: "NPUB30394", category: "HG"), disc: false)
        try gameFolder("BCUS98132", in: installed, sfo: ParamSFOBuilder.game(title: "Heavenly Sword", titleID: "BCUS98132", category: "GD"), disc: false)
        try write("BCES00001/PARAM.SFO", in: installed, ParamSFOBuilder.game(title: "Resistance DLC", titleID: "BCES00001", category: "GD"))
        try write("BCES00001/USRDIR/download1.edat", in: installed)
        try RealDisk.files.createDirectory(at: installed.appendingPathComponent("＄locks/BCUS98132_v"), withIntermediateDirectories: true)

        let games = await loadGames()
        let byFile = Dictionary(games.map { ($0.mediaURL.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })

        XCTAssertEqual(Set(byFile.keys), [
            "Heavenly Sword (USA).iso",
            "Top Level [NPEB00849].iso",
            "Journey Collector's Edition (USA).iso",
            "[BCES-00001]-Resistance Fall of Man",
            "Time Crisis - Razing Storm (Europe)",
            "NPUB30394",
        ])
        XCTAssertEqual(games.count, 6)
        XCTAssertEqual(byFile["[BCES-00001]-Resistance Fall of Man"]?.title, DiscNaming.prettify("Resistance: Fall of Man"))
        XCTAssertEqual(byFile["[BCES-00001]-Resistance Fall of Man"]?.serial, "BCES-00001")
        XCTAssertEqual(byFile["Time Crisis - Razing Storm (Europe)"]?.title, DiscNaming.prettify("Time Crisis: Razing Storm"))
        XCTAssertEqual(byFile["Time Crisis - Razing Storm (Europe)"]?.isLightGun, true)
        XCTAssertEqual(byFile["NPUB30394"]?.title, DiscNaming.prettify("Beyond Good & Evil HD"))
        XCTAssertEqual(byFile["NPUB30394"]?.serial, "NPUB-30394")
        XCTAssertTrue(games.allSatisfy { $0.emulatorID == BackendID.rpcs3 && $0.consoleKey == "ps3" })
    }

    func testDiscImagesTakeTitleAndSerialFromTheirParamSFO() async throws {
        let sfo = ParamSFOBuilder.game(title: "MotorStorm™", titleID: "BCUS98137")
        try write("MotorStorm (USA) (En,Fr,Es).iso", ISO9660Builder.image(files: ["PS3_GAME/PARAM.SFO": sfo]))
        // A PSN title wrapped in an image holds a .pkg, no PARAM.SFO: the
        // file name is all there is.
        try write("The House of the Dead III [NPEB00849].iso", ISO9660Builder.image(files: ["THE HOUS.PKG": Data([1])]))

        let byFile = Dictionary(uniqueKeysWithValues: await loadGames().map { ($0.mediaURL.lastPathComponent, $0) })

        XCTAssertEqual(byFile["MotorStorm (USA) (En,Fr,Es).iso"]?.title, DiscNaming.prettify("MotorStorm"))
        XCTAssertEqual(byFile["MotorStorm (USA) (En,Fr,Es).iso"]?.serial, "BCUS-98137")
        XCTAssertEqual(byFile["The House of the Dead III [NPEB00849].iso"]?.serial, "NPEB-00849")
        XCTAssertEqual(
            byFile["The House of the Dead III [NPEB00849].iso"]?.title,
            DiscNaming.prettify("The House of the Dead III [NPEB00849]")
        )
    }

    func testInstalledGameFilterKeepsOnlyHardDiskGames() {
        XCTAssertTrue(PS3GameScannerImpl.isInstalledGame(ParamSFOData(category: "HG")))
        XCTAssertFalse(PS3GameScannerImpl.isInstalledGame(ParamSFOData(category: "GD")))
        XCTAssertFalse(PS3GameScannerImpl.isInstalledGame(ParamSFOData(category: "DG")))
        XCTAssertFalse(PS3GameScannerImpl.isInstalledGame(ParamSFOData()))
    }

    func testScannerDepthIsBoundedAndSkipsHiddenEntries() throws {
        try write("one/A.iso")
        try write("one/two/B.iso")
        try write("one/._C.iso")
        try write(".hidden/D.iso")
        let scanner = MediaScannerImpl(fs: RealDisk.files)
        let directories = [MediaDirectoryConfig(path: media.path)]

        func names(_ depth: Int) -> [String] {
            scanner.scan(directories: directories, extensions: ["iso"], label: "t", directoryKind: "media", subfolders: SubfolderScan(depth: depth))
                .map(\.url.lastPathComponent).sorted()
        }

        XCTAssertEqual(names(0), [])
        XCTAssertEqual(names(1), ["A.iso"])
        XCTAssertEqual(names(2), ["A.iso", "B.iso"])
        let pruned = scanner.scan(
            directories: directories, extensions: ["iso"], label: "t", directoryKind: "media",
            subfolders: SubfolderScan(depth: 2) { $0.lastPathComponent == "two" }
        )
        XCTAssertEqual(pruned.map(\.url.lastPathComponent), ["A.iso"])
    }
}
