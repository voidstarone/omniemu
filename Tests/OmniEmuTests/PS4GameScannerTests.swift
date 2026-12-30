import XCTest
@testable import OmniEmu

/// Scans a real directory tree shaped like unpacked packages.
final class PS4GameScannerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = RealDisk.files.temporaryDirectory
            .appendingPathComponent("PS4GameScannerTests-\(UUID().uuidString)", isDirectory: true)
        try RealDisk.files.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? RealDisk.files.removeItem(at: root)
    }

    private func write(_ path: String, _ data: Data = Data()) throws {
        let url = root.appendingPathComponent(path)
        try RealDisk.files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try RealDisk.files.writeData(data, to: url, options: [])
    }

    private func games() -> [ConsoleGame] {
        PS4GameScannerImpl(label: "test", mediaScanner: MediaScannerImpl(fs: RealDisk.files), fs: RealDisk.files)
            .games(in: [MediaDirectoryConfig(path: root.path)]) { _ in true }
    }

    func testListsGamesButNotTheirUpdatesOrPackages() throws {
        try write("games/Bloodborne GOTY/CUSA03173/eboot.bin")
        try write("games/Bloodborne GOTY/CUSA03173/sce_sys/param.sfo", ParamSFOBuilder.game(title: "Bloodborne™", titleID: "CUSA03173", category: "gd"))
        try write("games/Bloodborne GOTY/CUSA03173-UPDATE/eboot.bin")
        try write("games/Bloodborne GOTY/CUSA03173-UPDATE/sce_sys/param.sfo", ParamSFOBuilder.game(title: "Bloodborne™", titleID: "CUSA03173", category: "gp"))
        try write("games/Bloodborne GOTY/Game.pkg")
        // A PlayStation 3 game has no sce_sys.
        try write("BLES00680/EBOOT.BIN")

        let games = games()
        XCTAssertEqual(games.map(\.title), ["Bloodborne"])
        XCTAssertEqual(games.map(\.serial), ["CUSA-03173"])
        XCTAssertEqual(games.map(\.media.url.lastPathComponent), ["CUSA03173"])
    }
}
