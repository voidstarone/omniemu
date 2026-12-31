import XCTest
@testable import OmniEmu

/// Which console a dropped file is for.
final class GameDetectionTests: XCTestCase {
    private struct Discs: DiscFileReading, NintendoDiscReading {
        var contents: [String: [String: Data]] = [:]
        var nintendo: [String: NintendoDisc.Platform] = [:]
        func contents(ofFile path: String, inImage url: URL, maxBytes: Int) -> Data? { contents[url.lastPathComponent]?[path] }
        func disc(at url: URL) -> NintendoDisc? {
            nintendo[url.lastPathComponent].map { NintendoDisc(platform: $0, gameID: nil, title: nil) }
        }
    }

    private struct Zips: ZipDirectoryReading {
        var names: [String: [String]] = [:]
        func members(ofArchive url: URL) -> [ZipMember]? {
            names[url.lastPathComponent]?.map { ZipMember(path: $0.split(separator: "/").map(String.init), size: 524_288, crc32: 0) }
        }
    }

    private struct Sets: ArcadeSetNaming {
        func isArcadeSet(_ name: String) -> Bool { ["pacman", "mslug"].contains(name) }
        func isArcadeBIOS(_ name: String) -> Bool { name == "pgm" }
        func isNeoGeoSet(_ name: String) -> Bool { name == "mslug" }
    }

    private var fs = FakeFS()

    private func detect(_ path: String, _ contents: Data = Data(), discs: Discs = Discs(), zips: Zips = Zips()) throws -> DetectedGame? {
        let url = URL(fileURLWithPath: "/d/\(path)", isDirectory: false)
        try fs.writeData(contents, to: url, options: [])
        let identifier = LibretroGameIdentifierImpl(zipReader: zips, discReader: discs, files: fs)
        return GameDetectorChainImpl(detectors: [
            CartridgeDetectorImpl(files: fs), DiscDetectorImpl(discs: discs, nintendoDiscs: discs, files: fs),
            CompressedDiscDetectorImpl(files: fs), ArchiveDetectorImpl(zips: zips, identifier: identifier, sets: Sets()),
            SerialDetectorImpl(), FileTypeDetectorImpl(identifier: identifier, files: fs),
        ]).detect(url)
    }

    private func bytes(_ size: Int, _ parts: [Int: [UInt8]]) -> Data {
        var data = Data(count: size)
        for (offset, part) in parts { data.replaceSubrange(offset ..< offset + part.count, with: part) }
        return data
    }

    func testCartridgesGoByTheirHeadersWhateverTheirNames() throws {
        func text(_ value: String) -> [UInt8] { Array(value.utf8) }
        let logo: [UInt8] = [0xCE, 0xED, 0x66, 0x66, 0xCC, 0x0D, 0x00, 0x0B]
        let cases: [(String, Data, String, String)] = [
            ("nes", bytes(40976, [0: text("NES\u{1A}")]), "nes", "nes"),
            ("gb", bytes(32768, [0x104: logo]), "gb", "gb"),
            ("gbc", bytes(32768, [0x104: logo, 0x143: [0xC0]]), "gbc", "gbc"),
            ("nds", bytes(65536, [0xC0: [0x24, 0xFF, 0xAE, 0x51]]), "nds", "nds"),
            ("gba", bytes(65536, [4: [0x24, 0xFF, 0xAE, 0x51]]), "gba", "gba"),
            ("n64", bytes(65536, [0: [0x37, 0x80, 0x40, 0x12]]), "n64", "v64"),
            ("genesis", bytes(65536, [0x100: text("SEGA GENESIS")]), "genesis", "md"),
            ("sms", bytes(32768, [0x7FF0: text("TMR SEGA"), 0x7FFF: [0x4C]]), "sms", "sms"),
            ("gamegear", bytes(32768, [0x7FF0: text("TMR SEGA"), 0x7FFF: [0x6C]]), "gamegear", "gg"),
            ("snes", bytes(65536, [0x7FC0: text("A GAME               "), 0x7FD5: [0x20], 0x7FDC: [0xCB, 0xED, 0x34, 0x12]]), "snes", "sfc"),
            ("a7800", bytes(1024, [1: text("ATARI7800")]), "a7800", "a78"),
        ]
        for (name, data, console, type) in cases {
            XCTAssertEqual(try detect("\(name).bin", data), .certain(console, fileType: type), name)
        }
    }

    func testDiscsGoByWhatIsOnThem() throws {
        let discs = Discs(
            contents: [
                "a.iso": ["SYSTEM.CNF": Data("BOOT2 = cdrom0:\\SLES_503.60;1".utf8)],
                "b.bin": ["SYSTEM.CNF": Data("BOOT = cdrom:\\SLPS_001.23;1".utf8)],
                "c.iso": ["PSP_GAME/PARAM.SFO": Data()], "d.iso": ["PS3_GAME/PARAM.SFO": Data()],
            ],
            nintendo: ["e.iso": .wii, "f.iso": .gameCube]
        )
        XCTAssertEqual(try detect("a.iso", discs: discs), .certain("ps2", region: .europe))
        XCTAssertEqual(try detect("b.bin", discs: discs), .certain("psx", region: .japan))
        XCTAssertEqual(try detect("c.iso", discs: discs), .certain("psp"))
        XCTAssertEqual(try detect("d.iso", discs: discs), .certain("ps3"))
        XCTAssertEqual(try detect("e.iso", discs: discs), .certain("wii"))
        XCTAssertEqual(try detect("f.iso", discs: discs), .certain("gamecube"))
        // A cue sheet is told by its tracks.
        try fs.writeData(bytes(4096, [16: Array("SEGA SEGASATURN".utf8)]), to: URL(fileURLWithPath: "/d/t.bin"), options: [])
        XCTAssertEqual(try detect("t.cue", Data("FILE \"t.bin\" BINARY".utf8)), .certain("saturn"))
        XCTAssertEqual(try detect("cd.bin", bytes(4096, [0: Array("SEGADISCSYSTEM".utf8)])), .certain("segacd"))
    }

    func testCompressedDiscsNarrowTheChoice() throws {
        func chd(_ tag: String) -> Data {
            bytes(200, [0: Array("MComprHD".utf8), 55: [100], 100: Array(tag.utf8)])
        }
        XCTAssertEqual(try detect("a.chd", chd("CHGD")), .certain("dreamcast"))
        XCTAssertEqual(try detect("a.chd", chd("DVD ")), .possible(["ps2", "psp"]))
        XCTAssertEqual(try detect("a.chd", chd("CHT2"))?.isCertain, false)
        XCTAssertEqual(try detect("Saturn/a.chd", chd("CHT2")), .certain("saturn"), "its folder tells")
        XCTAssertEqual(try detect("Tekken 3 (SLUS-00402).chd", chd("CHT2")), .certain("psx", region: .usa))
    }

    func testDoubtfulFilesAreNeverGuessed() throws {
        let iso = try XCTUnwrap(detect("Game.iso"))
        XCTAssertFalse(iso.isCertain)
        XCTAssertTrue(Set(["ps2", "psp", "gamecube", "wii", "ps3", "segacd", "psx"]).isSubset(of: iso.consoles))
        XCTAssertEqual(try detect("Game.mdf")?.isCertain, false, "one console reads them, but others' discs look the same")
        XCTAssertEqual(try detect("Pitfall.bin", Data(repeating: 1, count: 4096))?.isCertain, false)
        XCTAssertNil(try detect("README.md", Data(repeating: 1, count: 400)))
        XCTAssertNil(try detect("photo.jpg", Data(repeating: 1, count: 4096)))
        XCTAssertEqual(try detect("Game.sfc", Data(repeating: 1, count: 1024)), .certain("snes"))
    }

    func testZips() throws {
        let zips = Zips(names: [
            "Game.zip": ["readme.txt", "Game.z64"], "Doom.zip": ["DOOM/DOOM.EXE"], "pacman.zip": ["pacman.6e"],
            "mslug.zip": ["201-p1.bin"], "chips.zip": ["ic1.u5", "ic2.u6"], "disc.zip": ["Game.iso"], "photos.zip": ["a.jpg"],
        ])
        XCTAssertEqual(try detect("Game.zip", zips: zips), .certain("n64"))
        XCTAssertEqual(try detect("Doom.zip", zips: zips), .certain("dos"))
        XCTAssertEqual(try detect("pacman.zip", zips: zips), .certain("arcade"))
        XCTAssertEqual(try detect("mslug.zip", zips: zips), .possible(["neogeo", "arcade"]))
        XCTAssertEqual(try detect("chips.zip", zips: zips), .possible(["arcade", "neogeo"]))
        XCTAssertNil(try detect("disc.zip", zips: zips))
        XCTAssertNil(try detect("photos.zip", zips: zips))
    }

    // MARK: - Drops

    private func analyze(_ paths: [String], zips: Zips = Zips()) throws -> DropAnalysis {
        let identifier = LibretroGameIdentifierImpl(zipReader: zips, discReader: Discs(), files: fs)
        return try DropAnalyzerImpl(
            detector: GameDetectorChainImpl(detectors: [
                ArchiveDetectorImpl(zips: zips, identifier: identifier, sets: Sets()), FileTypeDetectorImpl(identifier: identifier, files: fs),
            ]),
            firmware: LibretroFirmwareStoreImpl(directory: URL(fileURLWithPath: "/system", isDirectory: true), files: fs),
            sets: Sets(), files: fs
        ).analyze(paths.map { URL(fileURLWithPath: $0) })
    }

    func testTracksAndPlaylistsBecomeTheGameTheyBelongTo() throws {
        fs.addDir("/drop")
        fs.write("/drop/A.cue", "FILE \"A (Track 1).bin\" BINARY\nFILE \"A (Track 2).bin\" BINARY")
        fs.write("/drop/A (Track 1).bin", "1")
        fs.write("/drop/A (Track 2).bin", "2")
        let expected = ["A.cue", "A (Track 1).bin", "A (Track 2).bin"]
        for dropped in [["/drop/A.cue"], ["/drop/A (Track 1).bin"], ["/drop/A (Track 2).bin", "/drop/A.cue"], ["/drop"]] {
            let games = try analyze(dropped).games
            XCTAssertEqual(games.map(\.url.lastPathComponent), ["A.cue"], "\(dropped)")
            XCTAssertEqual(games.first?.files.files.map(\.path), expected)
        }
        fs.write("/drop/A.m3u", "A.cue\n")
        XCTAssertEqual(try analyze(["/drop/A.m3u"]).games.map(\.url.lastPathComponent), ["A.cue"])
    }

    func testFoldersThatAreGamesStayWhole() throws {
        for path in ["/Keen", "/Many", "/BLUS30001", "/BLUS30001/PS3_GAME", "/BLUS30001/PS3_GAME/USRDIR"] { fs.addDir(path) }
        fs.write("/Keen/KEEN.EXE", "x")
        fs.write("/Keen/DATA.CK1", "x")
        fs.write("/BLUS30001/PS3_GAME/USRDIR/EBOOT.BIN", "x")
        fs.write("/Many/a.nes", "x")
        fs.write("/Many/b.sfc", "x")
        fs.write("/Many/notes.txt", "x")
        let analysis = try analyze(["/Keen", "/BLUS30001", "/Many"])
        XCTAssertEqual(analysis.games.map(\.detected.consoles), [["dos"], ["ps3"], ["nes"], ["snes"]])
        XCTAssertEqual(analysis.games.map(\.isFolder), [true, true, false, false])
        XCTAssertEqual(analysis.unsupported, [], "files beside games in a folder are not worth a message")
        XCTAssertEqual(try analyze(["/Many/notes.txt"]).unsupported.map(\.lastPathComponent), ["notes.txt"])
    }

    /// Its eboot.bin is a PlayStation 3's EBOOT.BIN on most disks.
    func testPlayStation4FoldersAreNotTakenForPlayStation3() throws {
        for path in ["/CUSA03173", "/CUSA03173/sce_sys"] { fs.addDir(path) }
        for file in ["eboot.bin", "EBOOT.BIN", "sce_sys/param.sfo"] { fs.write("/CUSA03173/\(file)", "x") }
        XCTAssertEqual(try analyze(["/CUSA03173"]).games.map(\.detected.consoles), [["ps4"]])
        XCTAssertFalse(PS3GameScannerImpl.isGameFolder(URL(fileURLWithPath: "/CUSA03173"), fs: fs))
    }

    /// The programs inside must not be taken for homebrew.
    func testWiiUFoldersAreGamesOnlyWhenTheyStartByThemselves() throws {
        for (folder, id) in [("/Game", "00050000101C9500"), ("/Update", "0005000E101C9500")] {
            for part in ["", "/code", "/content", "/meta"] { fs.addDir(folder + part) }
            fs.write("\(folder)/code/game.rpx", "x")
            fs.write("\(folder)/meta/meta.xml", "<menu><title_id>\(id)</title_id></menu>")
        }
        let game = try analyze(["/Game"])
        XCTAssertEqual(game.games.map(\.detected.consoles), [["wiiu"]])
        XCTAssertEqual(game.games.map(\.isFolder), [true])
        let update = try analyze(["/Update"])
        XCTAssertEqual(update.games, [])
        XCTAssertEqual(update.unsupported.map(\.lastPathComponent), ["Update"])
    }

    func testBIOSFilesArePutAside() throws {
        // The lenient one lists files as if they were empty folders.
        fs = FakeFS(strict: true)
        fs.addDir("/b")
        let ps2 = Data("ROMVER".utf8) + Data(count: (4 << 20) - 6)
        let ps1 = Data("Sony Computer Entertainment Inc.".utf8) + Data(count: (512 << 10) - 32)
        try fs.writeData(ps2, to: URL(fileURLWithPath: "/b/whatever.bin"), options: [])
        try fs.writeData(ps1, to: URL(fileURLWithPath: "/b/SCPH1001.BIN"), options: [])
        fs.write("/b/neogeo.zip", "PK sm1.sm1")
        fs.write("/b/mslug.zip", "PK sm1.sm1")
        fs.write("/b/pgm.zip", "PK")
        fs.write("/b/x.pkg", "")
        let analysis = try analyze(
            ["whatever.bin", "SCPH1001.BIN", "neogeo.zip", "mslug.zip", "pgm.zip", "x.pkg"].map { "/b/" + $0 },
            zips: Zips(names: ["mslug.zip": ["201-p1.bin", "sm1.sm1"]])
        )
        XCTAssertEqual(analysis.bios.map(\.consoleKey), ["ps2", "psx", "neogeo", "arcade"])
        XCTAssertEqual(analysis.games.map(\.name), ["mslug"], "a merged set holds the BIOS but is a game")
        XCTAssertEqual(analysis.packages.map(\.lastPathComponent), ["x.pkg"])
    }

    func testRegions() {
        XCTAssertEqual(GameRegion(fileName: "Ico (Europe).iso"), .europe)
        XCTAssertEqual(GameRegion(fileName: "Ico (France) (Disc 1).iso"), .europe)
        XCTAssertEqual(GameRegion(fileName: "Ico [SCPS-11003].iso"), .japan)
        XCTAssertEqual(GameRegion(fileName: "Ico (USA).iso"), .usa)
        XCTAssertNil(GameRegion(fileName: "Ico (World).iso"))
        XCTAssertNil(GameRegion(fileName: "Ico.iso"))
    }
}
