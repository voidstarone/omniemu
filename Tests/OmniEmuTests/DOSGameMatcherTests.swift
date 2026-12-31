import Clocks
import GameContents
import XCTest
@testable import OmniEmu

// MARK: - Fixtures

/// Catalogs built in memory. Rarity weights are logarithms of the catalog
/// size, so a realistic number of unrelated filler games is added: with
/// five games every file would look common.
enum DOSMatcherFixture {
    static let fillerCount = 2000

    static func fingerprints(_ releases: [(name: String, files: [(String, UInt64)])], fillers: Int = fillerCount) -> DOSFingerprintIndex {
        var builder = DOSFingerprintIndexBuilder()
        for release in releases {
            guard let parsed = DOSCenterReleaseName.parse(release.name) else {
                XCTFail("unparsed fixture release \(release.name)")
                continue
            }
            builder.add(parsed, files: release.files.map { DOSCenterDatParser.File(name: $0.0, size: $0.1) })
        }
        for index in 0 ..< fillers {
            let release = DOSCenterReleaseName.parse("Filler Game \(index) (1990)(Nobody) [Action].zip")!
            builder.add(release, files: [DOSCenterDatParser.File(name: "FILL\(index).EXE", size: 10_000 + UInt64(index))])
        }
        return builder.build()
    }

    static func libretro(_ games: [DOSDatGame], fillers: Int = fillerCount) -> DOSGameIndex {
        DOSGameIndex(games: games + (0 ..< fillers).map { index in
            DOSDatGame(title: "Filler Title \(index)", files: [DOSFileKey(name: "F\(index).EXE", size: 1, crc32: UInt32(index))])
        })
    }

    static func file(_ path: String, _ size: UInt64, crc: UInt32? = nil) -> DOSGameEvidence.File {
        let components = path.split(separator: "/").map(String.init)
        return DOSGameEvidence.File(name: components.last!, size: size, crc32: crc, depth: components.count - 1)
    }
}

final class FakeDOSGameCatalogs: DOSGameCatalogProviding, @unchecked Sendable {
    private let lock = NSLock()
    private let stored: DOSGameCatalog
    private var refreshes = 0

    init(_ catalog: DOSGameCatalog = DOSGameCatalog(libretro: nil, fingerprints: nil)) {
        stored = catalog
    }

    var refreshCount: Int { lock.withLock { refreshes } }

    func cachedCatalog() async -> DOSGameCatalog { stored }
    func catalog() async -> DOSGameCatalog { stored }
    func refresh() async { lock.withLock { refreshes += 1 } }
}

final class FakeDOSIdentificationCache: DOSIdentificationCaching, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: DOSIdentificationCacheEntry]

    init(_ entries: [String: DOSIdentificationCacheEntry] = [:]) {
        self.entries = entries
    }

    var saved: [String: DOSIdentificationCacheEntry] { lock.withLock { entries } }

    func load() -> [String: DOSIdentificationCacheEntry] { lock.withLock { entries } }
    func save(_ entries: [String: DOSIdentificationCacheEntry]) { lock.withLock { self.entries = entries } }
}

final class StubDOSEvidenceReader: DOSGameEvidenceReading, @unchecked Sendable {
    private let lock = NSLock()
    private let files: [String: [DOSGameEvidence.File]]
    private var reads: [String] = []

    init(_ files: [String: [DOSGameEvidence.File]]) {
        self.files = files
    }

    var readNames: [String] { lock.withLock { reads } }

    func evidence(for media: URL, name: String) -> DOSGameEvidence? {
        lock.withLock { reads.append(name) }
        return files[media.lastPathComponent].map { DOSGameEvidence(name: name, files: $0) }
    }
}

struct StubDOSAttributes: DOSFileAttributesReading {
    var byPath: [String: DOSFileAttributes] = [:]
    var fallback: DOSFileAttributes? = DOSFileAttributes(size: 1, modified: Date(timeIntervalSince1970: 0))

    func attributes(of url: URL) -> DOSFileAttributes? {
        byPath[url.path] ?? fallback
    }
}

// MARK: - Total DOS Collection dat

final class DOSCenterReleaseNameTests: XCTestCase {
    func testReadsTitleYearPublisherAndGenre() {
        let release = DOSCenterReleaseName.parse("WarCraft II- Tides of Darkness v1.22 (1996)(Blizzard Entertainment Inc.) [Strategy].zip")

        XCTAssertEqual(release, DOSCenterRelease(
            title: "WarCraft II: Tides of Darkness",
            year: "1996",
            publisher: "Blizzard Entertainment",
            genre: "Strategy",
            isDemo: false,
            isCompilation: false
        ))
    }

    func testSectionsBecomeColonsAndTheLastCompanyPublishes() {
        let release = DOSCenterReleaseName.parse(
            "Heretic - Episode One - City of the Damned v1.2 [SW] (1995)(Kixx XL, id Software, Inc.) [Action].zip"
        )
        XCTAssertEqual(release?.title, "Heretic: Episode One: City of the Damned")
        XCTAssertEqual(release?.publisher, "id Software")
    }

    func testFlagsMarkDemosAndCompilations() {
        let demo = DOSCenterReleaseName.parse("Alone in the Dark (demo) (1993)(Infogrames Europe SA) [Action, Adventure].zip")
        XCTAssertEqual(demo?.title, "Alone in the Dark")
        XCTAssertEqual(demo?.isDemo, true)

        let bundle = DOSCenterReleaseName.parse("Descent- Anniversary Edition (Installer) (1996)(Interplay) [Action, Compilation].zip")
        XCTAssertEqual(bundle?.isCompilation, true)
    }

    func testOnlyGamesParse() {
        XCTAssertNil(DOSCenterReleaseName.parse("Carmageddon (1997)(SCi Games Ltd.) [Manual].zip"))
        XCTAssertNil(DOSCenterReleaseName.parse("Heretic [SWR] (1994)(id Software, Inc.) [Cheat].zip"))
        XCTAssertNil(DOSCenterReleaseName.parse("no year or publisher.zip"))
        XCTAssertNotNil(DOSCenterReleaseName.parse("Grand Theft Auto v11.5 (En)(Fr) (1997)(ASC Games) [Action, Racing - Driving].zip"))
    }
}

final class DOSCenterDatParserTests: XCTestCase {
    static let sample = """
    \u{FEFF}DOSCenter (
    \tName:The DOS Collection .dat
    )
    game (
    \tname "Abuse v1.05 [SW] (1995)(Crack Dot Com) [Action].zip"
    \tfile ( name ABUSE.EXE size 12345 date 1995/01/01 00:00:00 crc 0A1B2C3D )
    \tfile ( name data\\Levels\\level00.spe size 2048 date 1995/01/01 00:00:00 crc 0A1B2C3E )
    \tfile ( name Read Me.txt size 99 crc 0A1B2C3F )
    )

    game (
    \tname "Abuse (1995)(Crack Dot Com) [Manual].zip"
    \tfile ( name MANUAL.PDF size 5000 date 2014/01/01 00:00:00 crc 00000001 )
    )
    """

    func testReadsGameReleasesAndTheirFiles() {
        var visited: [(DOSCenterRelease, [DOSCenterDatParser.File])] = []
        DOSCenterDatParser.parse(Self.sample) { visited.append(($0, $1)) }

        XCTAssertEqual(visited.count, 1, "the manual is not a game")
        XCTAssertEqual(visited.first?.0.title, "Abuse")
        XCTAssertEqual(visited.first?.1, [
            DOSCenterDatParser.File(name: "ABUSE.EXE", size: 12345),
            DOSCenterDatParser.File(name: "LEVEL00.SPE", size: 2048),
            DOSCenterDatParser.File(name: "READ ME.TXT", size: 99),
        ])
    }

    func testGamesAreWholeWhereverThePartsOfTheFileMeet() throws {
        let fs = FakeFS(), dat = URL(fileURLWithPath: "/cache/tdc.dat"), filler = String(repeating: "x", count: 97)
        let lines = (0 ..< 30_000).map { "game (\n\tname \"Game \($0) (1995)(Maker) [Action].zip\"\n\tfile ( name \(filler).EXE size \($0) )\n)\n" }
        let text = "DOSCenter (\n)\n" + lines.joined()
        XCTAssertGreaterThan(text.utf8.count, 3 << 20)
        fs.addDir("/cache")
        try fs.writeData(Data(text.utf8), to: dat, options: [])
        var next: UInt64 = 0
        try DOSCenterDatParser.parse(contentsOf: dat, on: fs) { release, files in
            XCTAssertEqual(release.title, "Game \(next)")
            XCTAssertEqual(files.map(\.size), [next])
            next += 1
        }
        XCTAssertEqual(next, 30_000)
    }

    func testStreamsAFileOnDiskAndRejectsOtherFormats() throws {
        let folder = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try RealDisk.files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? RealDisk.files.removeItem(at: folder) }
        let dat = folder.appendingPathComponent("tdc.dat")
        try RealDisk.files.writeData(Data(Self.sample.utf8), to: dat, options: [])

        var titles: [String] = []
        try DOSCenterDatParser.parse(contentsOf: dat, on: RealDisk.files) { release, _ in titles.append(release.title) }
        XCTAssertEqual(titles, ["Abuse"])

        let other = folder.appendingPathComponent("other.dat")
        try RealDisk.files.writeData(Data("clrmamepro (\n)\n".utf8), to: other, options: [])
        XCTAssertThrowsError(try DOSCenterDatParser.parse(contentsOf: other, on: RealDisk.files) { _, _ in })
    }
}

final class DOSFingerprintIndexTests: XCTestCase {
    private func index() -> DOSFingerprintIndex {
        DOSMatcherFixture.fingerprints([
            ("Doom v1.9 [SW] (1995)(id Software, Inc.) [Action].zip", [("DOOM.EXE", 700_000), ("DOOM1.WAD", 4_000_000), ("DEFAULT.CFG", 500)]),
            ("Doom v1.2 (1993)(id Software, Inc.) [Action].zip", [("DOOM.EXE", 600_000), ("DOOM1.WAD", 4_000_000)]),
            ("Heretic (1994)(id Software, Inc.) [Action].zip", [("HERETIC.EXE", 717_239), ("DOOM1.WAD", 4_000_000)]),
            ("Big Box (1996)(Someone) [Action, Compilation].zip", [("HERETIC.EXE", 717_239)]),
        ], fillers: 3)
    }

    func testKeysCountTitleFamiliesNotReleases() {
        let index = index()
        let wad = index.entries(forKey: DOSFileFingerprint.key(name: "doom1.wad", size: 4_000_000))
        XCTAssertEqual(wad.count, 3, "every release that keeps it")
        XCTAssertEqual(Set(wad.map(\.families)), [2], "Doom's two releases are one family, Heretic the other")
        XCTAssertTrue(index.entries(forKey: DOSFileFingerprint.key(name: "DEFAULT.CFG", size: 500)).isEmpty, "too small to tell games apart")
        XCTAssertEqual(index.familyCount, 5, "Doom, Heretic and three fillers; the compilation is left out")
    }

    func testNamesKeepOneReleasePerFamily() {
        let index = index()
        XCTAssertEqual(index.releases(forName: DOSFileFingerprint.name("DOOM.EXE")).count, 1)
        XCTAssertEqual(index.releases(forName: DOSFileFingerprint.name("DOOM1.WAD")).count, 2, "a large data file is named too")
        XCTAssertTrue(index.releases(forName: DOSFileFingerprint.name("DEFAULT.CFG")).isEmpty)
    }

    func testSurvivesTheBinaryCache() throws {
        let index = index()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let decoded = try PropertyListDecoder().decode(DOSFingerprintIndex.self, from: encoder.encode(index))

        XCTAssertEqual(decoded, index)
        XCTAssertEqual(decoded.entries(forKey: DOSFileFingerprint.key(name: "HERETIC.EXE", size: 717_239)).map(\.release), [2])
    }
}

final class DOSFingerprintDatabaseTests: XCTestCase {
    private struct Downloader: FileDownloading {
        let response: HTTPResponse
        func download(_ url: URL, to destination: URL) async -> HTTPResponse { response }
    }

    /// Writes the dat where unzip would have.
    private struct Extractor: ZipExtracting {
        let text: String
        func extract(member: String, from archive: URL, into directory: URL) async throws -> URL {
            try RealDisk.files.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent(member)
            try RealDisk.files.writeData(Data(text.utf8), to: file, options: [])
            return file
        }
    }

    func testBuildsOnRefreshAndScansReadTheCache() async throws {
        let cache = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? RealDisk.files.removeItem(at: cache) }
        let database = DOSFingerprintDatabaseImpl(
            cacheDirectory: cache,
            downloader: Downloader(response: .ok(Data())),
            extractor: Extractor(text: DOSCenterDatParserTests.sample),
            fs: RealDisk.files, clock: DateClockImpl()
        )

        let before = await database.cachedIndex()
        XCTAssertNil(before, "a scan never downloads")
        await database.refresh()

        let reopened = DOSFingerprintDatabaseImpl(
            cacheDirectory: cache,
            downloader: Downloader(response: .failed("offline")),
            extractor: Extractor(text: ""),
            fs: RealDisk.files, clock: DateClockImpl()
        )
        let cached = await reopened.cachedIndex()
        XCTAssertEqual(cached?.releases.map(\.title), ["Abuse"])
    }

    func testAFailedDownloadLeavesNoIndex() async {
        let cache = RealDisk.files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? RealDisk.files.removeItem(at: cache) }
        let database = DOSFingerprintDatabaseImpl(
            cacheDirectory: cache,
            downloader: Downloader(response: .failed("App Transport Security")),
            extractor: Extractor(text: DOSCenterDatParserTests.sample),
            fs: RealDisk.files, clock: DateClockImpl()
        )
        let index = await database.index()
        XCTAssertNil(index)
    }
}

// MARK: - Titles

final class DOSTitleFormsTests: XCTestCase {
    func testArchiveNamesLoseTheirPackPrefixAndYear() {
        XCTAssertEqual(DOSTitleForms.archiveQuery("DOSBOX_WAR2").text, "war2")
        let moon = DOSTitleForms.archiveQuery("Under_a_Killing_Moon_1994")
        XCTAssertEqual(moon.text, "underakillingmoon")
        XCTAssertEqual(moon.year, "1994")
    }

    func testTitlesAreSpelledTheWaysArchivesAreNamed() {
        let forms = DOSTitleForms.archiveForms(of: "WarCraft II: Tides of Darkness")
        XCTAssertTrue(forms.isSuperset(of: ["warcraft2tidesofdarkness", "warcraft2", "warcraftii", "tidesofdarkness"]))
        XCTAssertTrue(DOSTitleForms.archiveForms(of: "Star Wars: X-Wing").contains("starwarsxwing"))
        XCTAssertTrue(DOSTitleForms.archiveForms(of: "Need for Speed, The").contains("needforspeed"))
    }

    func testStemsAndAbbreviations() {
        XCTAssertEqual(DOSTitleForms.stem("doom19s"), "doom")
        XCTAssertEqual(DOSTitleForms.stem("lemmdemo"), "lemm")
        XCTAssertEqual(DOSTitleForms.stem("pop"), "pop")
        XCTAssertTrue(DOSTitleForms.abbreviates("needfspd", "needforspeed"))
        XCTAssertTrue(DOSTitleForms.abbreviates("war2", "warcraft2"))
        XCTAssertFalse(DOSTitleForms.abbreviates("war2", "warcraft2tidesofdarknessandbeyondthedarkportal"), "too short for so long a title")
        XCTAssertFalse(DOSTitleForms.abbreviates("sky", "skyroads"), "three letters fit too much")
        XCTAssertFalse(DOSTitleForms.abbreviates("indyjones", "indianajonesandfateofatlantis"))
    }
}

final class DOSGameCatalogTests: XCTestCase {
    func testJoinsBothCatalogsByTitle() {
        let catalog = DOSGameCatalog(
            libretro: DOSGameIndex(games: [
                DOSDatGame(title: "Lemmings (Demo)", year: "1991", files: [DOSFileKey(name: "VGALEMMI.EXE", size: 1, crc32: 1)]),
                DOSDatGame(title: "Lemmings", year: "1991", files: [DOSFileKey(name: "LEMMINGS.BAT", size: 2, crc32: 2)]),
            ]),
            fingerprints: DOSMatcherFixture.fingerprints([
                ("Lemmings (demo) r910225 (1991)(Psygnosis Limited) [Strategy, Action].zip", [("VGALEMMI.EXE", 50_000)]),
                ("WarCraft II- Tides of Darkness (1995)(Blizzard Entertainment Inc.) [Strategy].zip", [("WAR2.EXE", 100_000)]),
            ], fillers: 0)
        )

        XCTAssertEqual(catalog.families.map(\.title), ["Lemmings", "WarCraft II: Tides of Darkness"])
        XCTAssertEqual(catalog.families[0].releases.count, 3)
        XCTAssertEqual(catalog.family(ofGame: 0), catalog.family(ofRelease: 0))
        XCTAssertEqual(catalog.families(forForm: "warcraft2"), [1])
        XCTAssertEqual(catalog.families(forName: "vgalemmi.exe"), [0])
        XCTAssertEqual(catalog.families(forName: "WAR2.EXE"), [1])
    }

    func testTitlesThatExtendOneAnotherAreRelated() {
        let catalog = DOSGameCatalog(libretro: DOSGameIndex(games: ["Carmageddon", "Carmageddon: Splat Pack", "Carmageddon II", "Star Wars: X-Wing", "Star Wars: Dark Forces"].map {
            DOSDatGame(title: $0, files: [DOSFileKey(name: "\($0).EXE", size: 1, crc32: 1)])
        }), fingerprints: nil)

        XCTAssertTrue(catalog.related(0, 1))
        XCTAssertTrue(catalog.related(0, 2), "a sequel extends the title too; both are offered, neither rivals")
        XCTAssertFalse(catalog.related(3, 4))
    }
}

// MARK: - Matching

final class DOSGameMatcherTests: XCTestCase {
    private let catalog = DOSGameCatalog(
        libretro: DOSMatcherFixture.libretro([
            DOSDatGame(title: "Quake", year: "1996", developer: "id Software", genre: "Action", files: [DOSFileKey(name: "QUAKE.EXE", size: 1, crc32: 1)]),
            DOSDatGame(title: "Quake 1.01 to 1.06 patch", year: "1996", files: [DOSFileKey(name: "PATCH.EXE", size: 2, crc32: 2)]),
        ]),
        fingerprints: DOSMatcherFixture.fingerprints([
            ("DOOM v1.9 [SW] (1995)(id Software, Inc.) [Action].zip", [("DOOM.EXE", 700_000), ("DOOM1.WAD", 4_000_000)]),
            ("DOOM v1.2 (1993)(id Software, Inc.) [Action].zip", [("DOOM.EXE", 600_000), ("DOOM1.WAD", 3_000_000)]),
            ("Duke Nukem 3D v1.3D [SWR] (1996)(3D Realms Entertainment, Inc.) [Action].zip",
             [("DUKE3D.EXE", 1_178_963), ("DUKE3D.GRP", 11_035_779), ("GAME.CON", 99_000)]),
            ("Duke Nukem's Penthouse Paradise (1997)(GT Interactive Software Corp.) [Action, Addon].zip",
             [("DUKE3D.EXE", 1_178_963), ("DUKE3D.GRP", 11_035_779), ("GAME.CON", 99_000)] + (1 ... 10).map { ("PENT\($0).MAP", 20_000 + UInt64($0)) }),
            ("Alpha (1990)(Somebody) [Action].zip", [("SHARED.DAT", 5000), ("ALPHA.EXE", 70_000)]),
            ("Beta (1990)(Somebody Else) [Action].zip", [("SHARED.DAT", 5000), ("BETA.EXE", 80_000)]),
            ("WarCraft II- Tides of Darkness v1.22 (1996)(Blizzard Entertainment Inc.) [Strategy].zip",
             [("WAR2.EXE", 100_000), ("WAR2DAT.MPQ", 2_000_000)]),
            ("Carmageddon (1997)(SCi Games Ltd.) [Action, Racing - Driving].zip", (1 ... 5).map { ("CAR\($0).DAT", 30_000 + UInt64($0)) }),
            ("Redneck Rampage (Installer) (1997)(Interplay Productions, Inc.) [Action].zip",
             (1 ... 5).map { ("CAR\($0).DAT", 30_000 + UInt64($0)) } + (1 ... 5).map { ("RR\($0).DAT", 40_000 + UInt64($0)) }),
            ("Under a Killing Moon (Installer) (1994)(Access Software, Inc.) [Adventure].zip", [("MOON.EXE", 123_456)]),
            ("Z (1996)(Virgin Interactive) [Strategy].zip", [("ZED.EXE", 654_321)]),
        ])
    )

    private func match(_ name: String, _ files: [DOSGameEvidence.File]) -> DOSGameMatch {
        DOSGameMatcher.match(DOSGameEvidence(name: name, files: files), catalog: catalog)
    }

    func testRareFilesIdentifyAndTheYearIsThePublishersFirst() {
        let found = match("game", [DOSMatcherFixture.file("DOOM.EXE", 700_000), DOSMatcherFixture.file("DATA/DOOM1.WAD", 4_000_000)])

        XCTAssertEqual(found.identified?.title, "DOOM")
        XCTAssertEqual(found.identified?.year, "1993", "the 1995 shareware release is not the game's year")
        XCTAssertEqual(found.identified?.publisher, "id Software")
    }

    func testAnAddOnHoldingTheGameRanksBelowIt() {
        let found = match("game", [
            DOSMatcherFixture.file("DUKE3D/DUKE3D.EXE", 1_178_963),
            DOSMatcherFixture.file("DUKE3D/DUKE3D.GRP", 11_035_779),
            DOSMatcherFixture.file("DUKE3D/GAME.CON", 99_000),
        ])
        XCTAssertEqual(found.identified?.title, "Duke Nukem 3D")
        XCTAssertEqual(found.candidates.map(\.title).prefix(2), ["Duke Nukem 3D", "Duke Nukem's Penthouse Paradise"])
    }

    func testFilesTwoGamesShareIdentifyNeither() {
        let found = match("pack", [DOSMatcherFixture.file("SHARED.DAT", 5000)])
        XCTAssertNil(found.identified)
    }

    func testOneExactLibretroProgramIdentifiesAlone() {
        let found = match("DOSBOX_QUAKE", [DOSMatcherFixture.file("QUAKE.EXE", 1, crc: 1), DOSMatcherFixture.file("PAK0.PAK", 18_000_000)])
        XCTAssertEqual(found.identified?.title, "Quake")
        XCTAssertEqual(found.identified?.genre, "Action")
    }

    func testAnotherVersionsNamesAndAnAbbreviatedArchiveNameAgree() {
        let found = match("DOSBOX_WAR2", [DOSMatcherFixture.file("WAR2.EXE", 99_999), DOSMatcherFixture.file("WAR2DAT.MPQ", 1_999_999)])
        XCTAssertEqual(found.identified?.title, "WarCraft II: Tides of Darkness")

        let unnamed = match("game", [DOSMatcherFixture.file("WAR2.EXE", 99_999)])
        XCTAssertNil(unnamed.identified, "one renamed program is not enough")
        XCTAssertEqual(unnamed.candidates.first?.title, "WarCraft II: Tides of Darkness", "but Find Match offers it")
    }

    func testTheArchiveNameDecidesBetweenCloseRivals() {
        let files = (1 ... 5).map { DOSMatcherFixture.file("DATA/CAR\($0).DAT", 30_000 + UInt64($0)) }

        XCTAssertEqual(match("DOSBOX_CARMDEMO", files).identified?.title, "Carmageddon")
        XCTAssertNil(match("game", files).identified, "without the name the two are too close")
    }

    func testANameAloneIdentifiesOnlyWhenLongAndUncontested() {
        let moon = match("Under_a_Killing_Moon_1994", [DOSMatcherFixture.file("UNKNOWN.ISO", 600_000_000)])
        XCTAssertEqual(moon.identified?.title, "Under a Killing Moon")
        XCTAssertEqual(moon.identified?.year, "1994")

        let zed = match("DOSBOX_Z", [DOSMatcherFixture.file("UNKNOWN.EXE", 1234)])
        XCTAssertNil(zed.identified, "one letter is too little to go on")
        XCTAssertEqual(zed.candidates.first?.title, "Z")

        let contradicted = match("Under_a_Killing_Moon", [DOSMatcherFixture.file("DOOM.EXE", 700_000), DOSMatcherFixture.file("DOOM1.WAD", 4_000_000)])
        XCTAssertEqual(contradicted.identified?.title, "DOOM", "the files outweigh a misleading name")
    }

    func testTheEvidentGameIsTheOneNoOtherComesNear() {
        func identity(_ title: String, _ score: Double) -> DOSGameIdentity {
            DOSGameIdentity(title: title, score: score)
        }
        let atlantis = identity("Indiana Jones and the Fate of Atlantis", 7.7)
        XCTAssertEqual(DOSGameMatch(identified: nil, candidates: [atlantis]).evident, atlantis, "alone, however weak")

        let duke = identity("Duke Nukem 3D", 11.8)
        XCTAssertEqual(DOSGameMatch(identified: nil, candidates: [duke, identity("NASCAR Racing CD", 7.7)]).evident, duke)

        let tied = DOSGameMatch(identified: nil, candidates: [identity("Shadoworlds", 10.7), identity("Shadow Warrior", 10.7)])
        XCTAssertNil(tied.evident)
        XCTAssertNil(DOSGameMatch(identified: nil, candidates: [identity("Shadoworlds", 10.7), identity("Shadow Warrior", 7.2)]).evident)

        let quake = identity("Quake", 24)
        XCTAssertEqual(DOSGameMatch(identified: quake, candidates: [quake]).evident, quake)
        XCTAssertNil(DOSGameMatch.none.evident)
    }

    func testAnEmptyCatalogMatchesNothing() {
        let empty = DOSGameCatalog(libretro: nil, fingerprints: nil)
        XCTAssertEqual(DOSGameMatcher.match(DOSGameEvidence(name: "doom", files: []), catalog: empty), .none)
    }
}

// MARK: - Reading games

final class DOSGameEvidenceReaderTests: XCTestCase {
    private struct StubZipReader: ZipDirectoryReading {
        let members: [ZipMember]
        func members(ofArchive url: URL) -> [ZipMember]? { members }
    }

    func testArchiveFilesComeFromTheCentralDirectory() {
        let fs = FakeFS()
        fs.addFile("/games/gta8.zip")
        let reader = DOSGameEvidenceReaderImpl(zipReader: StubZipReader(members: [
            ZipMember(path: ["__MACOSX", "GTA8", "._GTA.BAT"], size: 1, crc32: 1),
            ZipMember(path: ["GTA8", "GTA.BAT"], size: 4, crc32: 4),
            ZipMember(path: ["GTA8", "GTADOS", "DOS4GW.EXE"], size: 5, crc32: 5),
        ]), attributes: DOSFileAttributesReaderImpl(files: fs), fs: fs)

        let evidence = reader.evidence(for: URL(fileURLWithPath: "/games/gta8.zip"), name: "gta8")

        XCTAssertEqual(evidence, DOSGameEvidence(name: "gta8", files: [
            DOSGameEvidence.File(name: "GTA.BAT", size: 4, crc32: 4, depth: 1),
            DOSGameEvidence.File(name: "DOS4GW.EXE", size: 5, crc32: 5, depth: 2, isHelper: true),
        ]))
    }

    func testFolderFilesAreSizedAndTheirProgramsHashed() throws {
        let fs = FakeFS()
        fs.addDir("/games/Keen")
        fs.addDir("/games/Keen/DATA")
        try fs.writeData(Data("keen".utf8), to: URL(fileURLWithPath: "/games/Keen/KEEN.EXE"), options: [])
        fs.write("/games/Keen/DATA/LEVEL1.CK1", "level")
        let attributes = StubDOSAttributes(byPath: [
            "/games/Keen/KEEN.EXE": DOSFileAttributes(size: 4, modified: .distantPast),
            "/games/Keen/DATA/LEVEL1.CK1": DOSFileAttributes(size: 5, modified: .distantPast),
        ])
        let reader = DOSGameEvidenceReaderImpl(zipReader: StubZipReader(members: []), attributes: attributes, fs: fs)

        let evidence = reader.evidence(for: URL(fileURLWithPath: "/games/Keen", isDirectory: true), name: "Keen")

        XCTAssertEqual(evidence?.files.sorted { $0.name < $1.name }, [
            DOSGameEvidence.File(name: "KEEN.EXE", size: 4, crc32: CRC32.checksum(Data("keen".utf8)), depth: 0),
            DOSGameEvidence.File(name: "LEVEL1.CK1", size: 5, crc32: nil, depth: 1),
        ])
    }

    func testMissingMediaReadsNothing() {
        let reader = DOSGameEvidenceReaderImpl(zipReader: StubZipReader(members: []), attributes: StubDOSAttributes(), fs: FakeFS())
        XCTAssertNil(reader.evidence(for: URL(fileURLWithPath: "/games/gone.zip"), name: "gone"))
    }
}

// MARK: - Provider

@MainActor
final class DOSBoxStagingIdentificationTests: XCTestCase {
    private final class StubScanner: MediaScanning {
        func scan(directories: [MediaDirectoryConfig], extensions: Set<String>, label: String, directoryKind: String, subfolders: SubfolderScan) -> [ScannedMedia] {
            ["DOSBOX_ARENA.ZIP", "doom19s.zip"].map {
                ScannedMedia(directory: MediaDirectoryConfig(path: "/games"), url: URL(fileURLWithPath: "/games/\($0)"))
            }
        }

        func scanFolders(directories: [MediaDirectoryConfig], label: String, subfolders: SubfolderScan, isGame: (URL) -> Bool) -> [ScannedMedia] {
            []
        }
    }

    private let reader = StubDOSEvidenceReader([
        "DOSBOX_ARENA.ZIP": [DOSMatcherFixture.file("ARENA.BAT", 10, crc: 0xABCD)],
        "doom19s.zip": [DOSMatcherFixture.file("INSTALL.BAT", 10, crc: 0xABCD)],
    ])

    private func games(catalogs: DOSGameCatalogProviding, cache: DOSIdentificationCaching, attributes: DOSFileAttributesReading = StubDOSAttributes()) async -> [GameDefinition] {
        let provider = DOSBoxStagingProvider(
            config: EmulatorConfig(id: BackendID.dosboxStaging, displayName: "DOSBox Staging", executable: "/fake/dosbox"),
            workspace: DOSGameWorkspaceImpl(directory: URL(fileURLWithPath: "/support/dos"), fs: FakeFS(), extractor: UnreadableArchives()),
            scanner: DOSGameScannerImpl(
                label: "test", mediaScanner: StubScanner(), fs: FakeFS(), catalogs: catalogs,
                identifier: DOSGameScannerImpl.Identifier(reader: reader, attributes: attributes, cache: cache)
            ),
            fs: FakeFS(),
            processLauncher: IdleProcess(),
            inheritedEnvironment: [:]
        )
        return await withCheckedContinuation { continuation in
            provider.loadGames { continuation.resume(returning: $0) }
        }
    }

    private var catalog: DOSGameCatalog {
        let dat = DOSDatParser.parse(sampleDOSDat)
        return DOSGameCatalog(libretro: DOSMatcherFixture.libretro(dat.games), fingerprints: nil)
    }

    func testIdentifiedGamesTakeTheCatalogsFacts() async {
        let games = await games(catalogs: FakeDOSGameCatalogs(catalog), cache: FakeDOSIdentificationCache())

        let arena = games.first { $0.shortName == "DOSBOX_ARENA" }
        XCTAssertEqual(arena?.title, "Elder Scrolls, The: Arena")
        XCTAssertEqual(arena?.year, "1994")
        XCTAssertEqual(arena?.publisher, "Bethesda Softworks")
        XCTAssertEqual(arena?.genre, "Role-playing (RPG)")

        let doom = games.first { $0.shortName == "doom19s" }
        XCTAssertEqual(doom?.title, DOSGameScannerImpl.title(for: "doom19s"), "unidentified keeps its file name")
        XCTAssertNil(doom?.year)
    }

    func testWithoutCatalogsTitlesComeFromFileNames() async {
        let games = await games(catalogs: FakeDOSGameCatalogs(), cache: FakeDOSIdentificationCache())

        XCTAssertEqual(games.map(\.title), [DOSGameScannerImpl.title(for: "DOSBOX_ARENA"), DOSGameScannerImpl.title(for: "doom19s")])
        XCTAssertEqual(games.map(\.genre), [nil, nil])
        XCTAssertTrue(reader.readNames.isEmpty, "nothing to match against, so nothing is read")
    }

    func testUnchangedFilesAreNotReadAgain() async {
        let catalog = catalog
        let cache = FakeDOSIdentificationCache()
        _ = await games(catalogs: FakeDOSGameCatalogs(catalog), cache: cache)
        XCTAssertEqual(reader.readNames.count, 2)
        XCTAssertEqual(cache.saved["/games/DOSBOX_ARENA.ZIP"]?.identity?.title, "Elder Scrolls, The: Arena")

        let again = await games(catalogs: FakeDOSGameCatalogs(catalog), cache: cache)
        XCTAssertEqual(reader.readNames.count, 2, "both answered from the cache")
        XCTAssertEqual(again.first { $0.shortName == "DOSBOX_ARENA" }?.title, "Elder Scrolls, The: Arena")

        let changed = StubDOSAttributes(fallback: DOSFileAttributes(size: 2, modified: Date(timeIntervalSince1970: 0)))
        _ = await games(catalogs: FakeDOSGameCatalogs(catalog), cache: cache, attributes: changed)
        XCTAssertEqual(reader.readNames.count, 4, "a changed file is read again")
    }

    func testANewCatalogRedoesCachedConclusions() async {
        let cache = FakeDOSIdentificationCache([
            "/games/doom19s.zip": DOSIdentificationCacheEntry(
                attributes: DOSFileAttributes(size: 1, modified: Date(timeIntervalSince1970: 0)),
                catalogStamp: "an older catalog",
                identity: DOSGameIdentity(title: "Stale", score: 99)
            ),
        ])
        let games = await games(catalogs: FakeDOSGameCatalogs(catalog), cache: cache)
        XCTAssertNotEqual(games.first { $0.shortName == "doom19s" }?.title, "Stale")
    }
}

final class DOSGameCatalogStoreTests: XCTestCase {
    private struct Fingerprints: DOSFingerprintDatabase {
        var stored: DOSFingerprintIndex?
        func cachedIndex() async -> DOSFingerprintIndex? { stored }
        func index() async -> DOSFingerprintIndex? { stored }
    }

    func testJoinsTheCachedIndexesOnce() async {
        let store = DOSGameCatalogStore(
            libretro: FakeDOSGameDatabase(stored: DOSDatParser.parse(sampleDOSDat)),
            fingerprints: Fingerprints(stored: DOSMatcherFixture.fingerprints([], fillers: 2))
        )
        let first = await store.cachedCatalog()
        let second = await store.catalog()

        XCTAssertEqual(first.families.map(\.title), ["Abuse", "Elder Scrolls, The: Arena", "Filler Game 0", "Filler Game 1"])
        XCTAssertEqual(first.stamp, second.stamp)
    }
}

// MARK: - Find Match

final class DOSDatMatchSourceTests: XCTestCase {
    func testOffersWhatTheFilesPointAtBeforeTheTitleSearch() async {
        let dat = DOSDatParser.parse(sampleDOSDat)
        let source = DOSDatMatchSource(
            catalogs: FakeDOSGameCatalogs(DOSGameCatalog(libretro: DOSMatcherFixture.libretro(dat.games), fingerprints: nil)),
            evidenceReader: StubDOSEvidenceReader(["arena.zip": [DOSMatcherFixture.file("ARENA.BAT", 10, crc: 0xABCD)]]),
            artworkAgentID: "libretro-thumbnails"
        )
        let game = GameDefinition.fixture(shortName: "arena", emulatorID: BackendID.dosboxStaging, mediaPath: "/games/arena.zip", consoleKey: "dos")

        XCTAssertTrue(source.supports(game))
        guard case .found(let candidates) = await source.search("abuse", for: game) else { return XCTFail("expected results") }

        XCTAssertEqual(candidates.map(\.title), ["Elder Scrolls, The: Arena", "Abuse"])
        XCTAssertEqual(candidates.first?.detail, "Matches this game's files · 1994 · Bethesda Softworks")
        XCTAssertEqual(candidates.last?.detail, "1995 · Crack dot Com")
        XCTAssertEqual(candidates.first?.agentID, "libretro-thumbnails")
        XCTAssertEqual(candidates.map(\.evidence), [.gameFiles, .title], "only what the files single out")
    }

    func testOnlyDOSGamesAndAMissingCatalogFails() async {
        let source = DOSDatMatchSource(catalogs: FakeDOSGameCatalogs(), evidenceReader: StubDOSEvidenceReader([:]), artworkAgentID: "libretro-thumbnails")
        XCTAssertFalse(source.supports(GameDefinition.fixture(consoleKey: "ps2")))

        let outcome = await source.search("doom", for: GameDefinition.fixture(consoleKey: "dos"))
        guard case .failed = outcome else { return XCTFail("expected a failure, got \(outcome)") }
    }
}

// MARK: - Sample library

/// The 33 sample archives (names and member lists, in
/// Fixtures/DOSSampleGames.json) against the real catalogs. Runs only when
/// pointed at them, so the suite stays offline:
///
///     TEST_RUNNER_DOS_EVAL_LIBRETRO_DAT=/path/DOS.dat \
///     TEST_RUNNER_DOS_EVAL_TDC_DAT=/path/tdc_daily.dat xcodebuild test ...
///
/// TEST_RUNNER_DOS_EVAL_ARCHIVES=/path/to/the/zips also reads the real
/// archives, times it and checks they match as their fixtures do.
/// Without the TDC path the libretro-only fallback is measured.
final class DOSSampleLibraryEvaluationTests: XCTestCase {
    private struct Sample: Decodable {
        let archive: String
        let title: String
        let files: [[Value]]

        enum Value: Decodable {
            case text(String)
            case number(UInt64)

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let number = try? container.decode(UInt64.self) { self = .number(number) } else { self = .text(try container.decode(String.self)) }
            }

            var text: String { if case .text(let value) = self { return value } else { return "" } }
            var number: UInt64 { if case .number(let value) = self { return value } else { return 0 } }
        }

        var evidence: DOSGameEvidence {
            let files = files.compactMap { row -> DOSGameEvidence.File? in
                guard row.count == 3 else { return nil }
                let path = row[0].text.split(separator: "/").map(String.init)
                guard !path.contains(where: { $0 == "__MACOSX" || $0.hasPrefix(".") }) else { return nil }
                let name = path.last ?? ""
                let isProgram = DOSProgramPicker.programExtensions.contains((name as NSString).pathExtension.lowercased())
                return DOSGameEvidence.File(
                    name: name,
                    size: row[1].number,
                    crc32: UInt32(row[2].text, radix: 16),
                    depth: path.count - 1,
                    isHelper: isProgram && DOSProgramPicker.isHelper([name])
                )
            }
            return DOSGameEvidence(name: (archive as NSString).deletingPathExtension, files: files)
        }
    }

    func testSampleArchivesIdentifyWithoutWrongTitles() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let libretroPath = environment["DOS_EVAL_LIBRETRO_DAT"] else {
            throw XCTSkip("set TEST_RUNNER_DOS_EVAL_LIBRETRO_DAT (and _TDC_DAT) to evaluate the sample library")
        }
        let fixture = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "DOSSampleGames", withExtension: "json"))
        let samples = try JSONDecoder().decode([Sample].self, from: RealDisk.files.readData(from: fixture))
        let libretro = DOSDatParser.parse(try String(contentsOfFile: libretroPath, encoding: .utf8))
        var fingerprints: DOSFingerprintIndex?
        if let tdcPath = environment["DOS_EVAL_TDC_DAT"] {
            let start = Date()
            let built = try DOSFingerprintDatabaseImpl.build(from: URL(fileURLWithPath: tdcPath), on: RealDisk.files)
            print("DOS evaluation: built the TDC index in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let cached = try encoder.encode(built)
            let decodeStart = Date()
            fingerprints = try PropertyListDecoder().decode(DOSFingerprintIndex.self, from: cached)
            print("DOS evaluation: TDC cache \(cached.count / 1024) KB, read back in \(String(format: "%.2f", Date().timeIntervalSince(decodeStart))) s")
        }
        let catalogStart = Date()
        let catalog = DOSGameCatalog(libretro: libretro, fingerprints: fingerprints)
        print("DOS evaluation: joined the catalogs in \(String(format: "%.2f", Date().timeIntervalSince(catalogStart))) s")

        var correct = 0
        var wrong: [String] = []
        var missed: [String] = []
        let matchStart = Date()
        for sample in samples {
            let identity = DOSGameMatcher.match(sample.evidence, catalog: catalog).identified
            let line = "\(sample.archive) -> \(identity.map { "\($0.title) (\($0.year ?? "?"), \($0.publisher ?? "?"), score \(Int($0.score)))" } ?? "-")"
            print("DOS evaluation: \(line)")
            guard let identity else {
                missed.append(sample.archive)
                continue
            }
            if Self.names(identity.title, sample.title) { correct += 1 } else { wrong.append(line) }
        }
        print("DOS evaluation: matched \(samples.count) in \(String(format: "%.3f", Date().timeIntervalSince(matchStart))) s")
        print("DOS evaluation: \(fingerprints == nil ? "libretro only" : "libretro + TDC"): \(correct) correct, \(wrong.count) wrong, \(missed.count) missed \(missed)")

        if let directory = environment["DOS_EVAL_ARCHIVES"] {
            // The real archives (e.g. on a network share): reading their
            // directories is the scan's cost.
            let reader = DOSGameEvidenceReaderImpl(
                zipReader: ZipDirectoryReaderImpl(), attributes: DOSFileAttributesReaderImpl(files: RealDisk.files),
                fs: RealDisk.files
            )
            let scanStart = Date()
            var read = 0
            for sample in samples {
                let url = URL(fileURLWithPath: directory).appendingPathComponent(sample.archive)
                guard let evidence = reader.evidence(for: url, name: (sample.archive as NSString).deletingPathExtension) else { continue }
                read += 1
                let live = DOSGameMatcher.match(evidence, catalog: catalog).identified?.title
                XCTAssertEqual(live, DOSGameMatcher.match(sample.evidence, catalog: catalog).identified?.title, sample.archive)
            }
            print("DOS evaluation: read and matched \(read) archives in \(directory) in \(String(format: "%.2f", Date().timeIntervalSince(scanStart))) s")
        }

        XCTAssertEqual(wrong, [], "a wrong title is worse than none")
        XCTAssertGreaterThanOrEqual(correct, fingerprints == nil ? 16 : 30)
    }

    /// The same game: the same title, or the expected one with a subtitle
    /// ("Heretic: Episode One: ...", "Bust-A-Move 2: Arcade Edition").
    private static func names(_ found: String, _ expected: String) -> Bool {
        let key = DOSTitleForms.familyKey(expected)
        return DOSTitleForms.familyKey(found) == key
            || DOSTitleForms.familyKey(found.components(separatedBy: ":")[0]) == key
            || DOSTitleForms.familyKey(found).hasPrefix(key + " ") && found.contains(":")
    }
}
