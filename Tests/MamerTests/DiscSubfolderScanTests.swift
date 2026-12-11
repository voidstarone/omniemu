import XCTest
@testable import mamer

@MainActor
final class DiscSubfolderScanTests: XCTestCase {
    func testPerGameFolderCueListsOnceAndFlatScanIgnoresIt() throws {
        let fs = FakeFS()
        let root = URL(fileURLWithPath: "/media/discs", isDirectory: true)
        let folder = root.appendingPathComponent("Time Crisis 2", isDirectory: true)
        fs.addDir(root.path)
        fs.addDir(folder.path)
        fs.write(
            folder.appendingPathComponent("Time Crisis 2 (USA).cue").path,
            "FILE \"Time Crisis 2 (USA).bin\" BINARY\n  TRACK 01 MODE2/2352\n"
        )
        fs.addFile(folder.appendingPathComponent("Time Crisis 2 (USA).bin").path)
        fs.addFile(root.appendingPathComponent("Other.iso").path)

        let scanner = MediaScannerImpl(fs: fs)
        let directories = [MediaDirectoryConfig(path: root.path)]
        let extensions: Set<String> = ["cue", "bin", "iso"]

        let deep = scanner.scan(directories: directories, extensions: extensions, label: "t", directoryKind: "media", includeSubfolders: true)
        let games = CueSheet.droppingTracks(deep, fs: fs).map(\.url.lastPathComponent).sorted()
        XCTAssertEqual(games, ["Other.iso", "Time Crisis 2 (USA).cue"])

        let cue = folder.appendingPathComponent("Time Crisis 2 (USA).cue")
        XCTAssertEqual(
            PCSX2Provider.launchImage(for: cue, fs: fs).lastPathComponent,
            "Time Crisis 2 (USA).bin"
        )
        let iso = root.appendingPathComponent("Other.iso")
        XCTAssertEqual(PCSX2Provider.launchImage(for: iso, fs: fs), iso)

        let flat = scanner.scan(directories: directories, extensions: extensions, label: "t", directoryKind: "media")
        XCTAssertEqual(flat.map(\.url.lastPathComponent), ["Other.iso"])
    }
}
