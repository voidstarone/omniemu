import XCTest
@testable import mamer

final class MAMECatverStoreTests: XCTestCase {
    private var fs: FakeFS!
    private var cacheDir: URL!

    override func setUp() {
        super.setUp()
        fs = FakeFS()
        cacheDir = URL(fileURLWithPath: "/tmp/mamer-tests/catver-cache")
        fs.addDir(cacheDir.path)
    }

    private func makeExecutable(dir: String = "/tmp/mamer-tests/mame") -> String {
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
            allowDownload: false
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

        let first = await MAMECatverStore.loadCategories(
            executable: executable,
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false
        )
        XCTAssertEqual(first?["1942"], "Shooter / Flying Vertical")

        // Drop the local file: a second load must come from the JSON cache.
        try? fs.removeItem(at: localURL)
        let second = await MAMECatverStore.loadCategories(
            executable: executable,
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false
        )
        XCTAssertEqual(second, first)
    }

    func testNoLocalFileAndNoDownloadReturnsNil() async {
        let categories = await MAMECatverStore.loadCategories(
            executable: makeExecutable(),
            cacheDirectory: cacheDir,
            fs: fs,
            allowDownload: false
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

private extension FakeFS {
    func write(_ path: String, _ contents: String) {
        try? writeData(Data(contents.utf8), to: URL(fileURLWithPath: path), options: .atomic)
    }
}
