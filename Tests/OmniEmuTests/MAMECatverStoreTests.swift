import XCTest
@testable import OmniEmu

final class MAMECatverStoreTests: XCTestCase {
    private var fs: FakeFS!
    private var cacheDir: URL!

    override func setUp() {
        super.setUp()
        fs = FakeFS()
        cacheDir = URL(fileURLWithPath: "/tmp/omniemu-tests/catver-cache")
        fs.addDir(cacheDir.path)
    }

    private func makeExecutable(dir: String = "/tmp/omniemu-tests/mame") -> String {
        let executable = dir + "/mame"
        fs.addDir(dir)
        fs.addFile(executable)
        fs.executablePaths.insert(executable)
        return executable
    }

    // MARK: - Parsing

    func testParseCatverReadsCategorySection() {
        let text = """
        [FOLDER_SETTINGS]
        RootFolderIcon mame

        ;; catver.ini 0.289
        [ROOT_FOLDER]

        [Category]
        10yard=Sports / Football
        sf2=Fighter / Versus
        ; a comment line
        brokenline
        noequalshere

        [SomethingElse]
        notread=Puzzle
        """

        let categories = MAMECatverStore.parseCatver(text)

        XCTAssertEqual(categories, [
            "10yard": "Sports / Football",
            "sf2": "Fighter / Versus",
        ])
    }

    func testParseCatverEmptyAndGarbage() {
        XCTAssertEqual(MAMECatverStore.parseCatver(""), [:])
        XCTAssertEqual(MAMECatverStore.parseCatver("[Category]\n"), [:])
        XCTAssertEqual(MAMECatverStore.parseCatver("random text"), [:])
    }

    func testParseCatverHandlesClassicMacLineEndings() {
        // The reference catver.ini ships with \r line endings; the parser
        // must treat any newline character as a line break.
        let text = "[FOLDER_SETTINGS]\rRootFolderIcon mame\r\r[Category]\rsf2ce=Fighter / Versus\r005=Maze\r[VerAdded]\r"
        XCTAssertEqual(
            MAMECatverStore.parseCatver(text),
            ["sf2ce": "Fighter / Versus", "005": "Maze"]
        )
    }

    // MARK: - Loading

    func testLoadsLocalFileNextToExecutable() async {
        let executable = makeExecutable()
        let ini = """
        [Category]
        sf2=Fighter / Versus
        1942=Shooter / Flying Vertical
        """
        fs.write(URL(fileURLWithPath: executable).deletingLastPathComponent().appendingPathComponent("catver.ini").path, ini)

        let categories = await MAMECatverStore.loadCategories(
            executable: executable,
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false,
            http: OfflineNetwork(),
            versionResolver: MAMEVersionResolver(runner: ScriptedProcessRunner.failingToLaunch())
        )

        XCTAssertEqual(categories?["sf2"], "Fighter / Versus")
        XCTAssertEqual(categories?["1942"], "Shooter / Flying Vertical")
    }

    func testPersistsAndReusesCache() async {
        let executable = makeExecutable()
        let localURL = URL(fileURLWithPath: executable)
            .deletingLastPathComponent()
            .appendingPathComponent("catver.ini")
        fs.write(localURL.path, "[Category]\n1942=Shooter / Flying Vertical\n")

        let runner = ScriptedProcessRunner.printing("0.289 (mame0289)\n")
        let resolver = MAMEVersionResolver(runner: runner)

        let first = await MAMECatverStore.loadCategories(
            executable: executable,
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false,
            http: OfflineNetwork(),
            versionResolver: resolver
        )
        XCTAssertEqual(first?["1942"], "Shooter / Flying Vertical")
        XCTAssertNotNil(fs.string(atPath: cacheDir.appendingPathComponent("catver-0.289.json").path))

        // Drop the local file: a second load must come from the JSON cache.
        try? fs.removeItem(at: localURL)
        let second = await MAMECatverStore.loadCategories(
            executable: executable,
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false,
            http: OfflineNetwork(),
            versionResolver: resolver
        )
        XCTAssertEqual(second, first)
        XCTAssertEqual(runner.requests.count, 1, "the version is probed once per resolver")
    }

    /// Regression: a MAME that cannot report its version used to share one
    /// "catver-unknown.json" cache between every such binary.
    func testUndeterminedVersionNeverTouchesTheCache() async throws {
        let executable = makeExecutable()
        let localURL = URL(fileURLWithPath: executable)
            .deletingLastPathComponent()
            .appendingPathComponent("catver.ini")
        fs.write(localURL.path, "[Category]\n1942=Shooter / Flying Vertical\n")
        // A stale placeholder-keyed cache from an older build is ignored.
        fs.write(cacheDir.appendingPathComponent("catver-unknown.json").path, #"{"stale":"Maze"}"#)
        let resolver = MAMEVersionResolver(runner: ScriptedProcessRunner.failingToLaunch())

        let categories = await MAMECatverStore.loadCategories(
            executable: executable,
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false,
            http: OfflineNetwork(),
            versionResolver: resolver
        )

        XCTAssertEqual(categories, ["1942": "Shooter / Flying Vertical"])
        let cached = try fs.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: nil, options: [])
        XCTAssertEqual(cached.map(\.lastPathComponent), ["catver-unknown.json"], "nothing new is cached without a version")
    }

    func testNoLocalFileAndNoDownloadReturnsNil() async {
        let categories = await MAMECatverStore.loadCategories(
            executable: makeExecutable(),
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false,
            http: OfflineNetwork(),
            versionResolver: MAMEVersionResolver(runner: ScriptedProcessRunner.failingToLaunch())
        )
        XCTAssertNil(categories)
    }

    // MARK: - Genre mapping

    func testCatverCategoryMapsToGenreBucket() {
        XCTAssertEqual(GameGenre.bucket(for: "Fighter / Versus"), "Fighting")
        XCTAssertEqual(GameGenre.bucket(for: "Shooter / Flying Vertical"), "Shooter")
        XCTAssertEqual(GameGenre.bucket(for: "Sports / Football"), "Sports")
        XCTAssertEqual(GameGenre.bucket(for: "Platform / Run Jump"), "Platform")
    }
}
