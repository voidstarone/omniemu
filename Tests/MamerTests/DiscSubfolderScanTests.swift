import XCTest
@testable import mamer

@MainActor
final class DiscSubfolderScanTests: XCTestCase {
    func testPerGameFolderCueListsOnceAndFlatScanIgnoresIt() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Time Crisis 2", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "FILE \"Time Crisis 2 (USA).bin\" BINARY\n  TRACK 01 MODE2/2352\n".write(
            to: folder.appendingPathComponent("Time Crisis 2 (USA).cue"), atomically: true, encoding: .utf8)
        try Data([0]).write(to: folder.appendingPathComponent("Time Crisis 2 (USA).bin"))
        try Data([0]).write(to: root.appendingPathComponent("Other.iso"))

        let scanner = MediaScannerImpl()
        let directories = [MediaDirectoryConfig(path: root.path)]
        let extensions: Set<String> = ["cue", "bin", "iso"]

        let deep = scanner.scan(directories: directories, extensions: extensions, label: "t", directoryKind: "media", includeSubfolders: true)
        let games = CueSheet.droppingTracks(deep, fs: DefaultFileSystem()).map(\.url.lastPathComponent).sorted()
        XCTAssertEqual(games, ["Other.iso", "Time Crisis 2 (USA).cue"])

        let cue = folder.appendingPathComponent("Time Crisis 2 (USA).cue")
        XCTAssertEqual(
            PCSX2Provider.launchImage(for: cue, fs: DefaultFileSystem()).lastPathComponent,
            "Time Crisis 2 (USA).bin"
        )
        let iso = root.appendingPathComponent("Other.iso")
        XCTAssertEqual(PCSX2Provider.launchImage(for: iso, fs: DefaultFileSystem()), iso)

        let flat = scanner.scan(directories: directories, extensions: extensions, label: "t", directoryKind: "media")
        XCTAssertEqual(flat.map(\.url.lastPathComponent), ["Other.iso"])
    }
}
