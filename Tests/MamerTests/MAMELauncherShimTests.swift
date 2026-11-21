import XCTest
@testable import mamer

/// Captures launch arguments and lets tests fire termination.
@MainActor
private final class FakeProcessLauncher: ProcessLaunching {
    var isRunning = false
    var launchedPID: Int32? = 1234
    var lastArguments: [String] = []
    private var onTermination: (@MainActor () -> Void)?
    var launchResult = true

    func launch(
        executable: URL,
        arguments: [String],
        workingDirectory: URL?,
        environment: [String: String]?,
        label: String,
        onTermination: @escaping @MainActor () -> Void,
        onFailure: @escaping @MainActor (Error) -> Void
    ) -> Bool {
        self.isRunning = true
        self.lastArguments = arguments
        self.onTermination = onTermination
        return launchResult
    }

    func terminate() {
        isRunning = false
        onTermination?()
    }
}

@MainActor
final class MAMELauncherShimTests: XCTestCase {
    private func game(_ shortName: String, mediaPath: String) -> GameDefinition {
        GameDefinition(
            shortName: shortName,
            title: shortName,
            year: nil,
            publisher: nil,
            systemKey: "mame:arcade",
            systemTitle: "Arcade",
            emulatorID: "mame",
            mediaURL: URL(fileURLWithPath: mediaPath)
        )
    }

    private func makeTempMedia(_ fileName: String) throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("MamerShimTest-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let media = dir.appendingPathComponent(fileName)
        try Data("fake zip".utf8).write(to: media)
        return media
    }

    func testBuildArgumentsPrependsShimBeforeConfiguredRomPaths() {
        let launcher = MAMELauncher(executable: "/usr/bin/mame", romPath: ["/roms", "/more/roms"], processLauncher: FakeProcessLauncher())
        let args = launcher.buildArguments(
            game: game("hotd", mediaPath: "/roms/hotd(1).zip"),
            lightGuns: false,
            shimRomPath: "/tmp/shims"
        )

        XCTAssertEqual(args.prefix(2), ["-rompath", "/tmp/shims;/roms;/more/roms"])
        XCTAssertTrue(args.contains("hotd"))
    }

    func testBuildArgumentsWithoutShimKeepsConfiguredRomPaths() {
        let launcher = MAMELauncher(executable: "/usr/bin/mame", romPath: ["/roms"], processLauncher: FakeProcessLauncher())
        let args = launcher.buildArguments(game: game("hotd", mediaPath: "/roms/hotd.zip"), lightGuns: false)

        XCTAssertEqual(args.prefix(2), ["-rompath", "/roms"])
    }

    func testMakeRomShimCreatesSetNamedSymlink() throws {
        let fm = FileManager.default
        let media = try makeTempMedia("hotd(1).zip")
        defer { try? fm.removeItem(at: media.deletingLastPathComponent()) }

        let launcher = MAMELauncher(executable: "/usr/bin/mame", processLauncher: FakeProcessLauncher())
        let shimDir = launcher.makeRomShim(for: game("hotd", mediaPath: media.path))

        XCTAssertNotNil(shimDir)
        let link = URL(fileURLWithPath: shimDir!).appendingPathComponent("hotd.zip")
        XCTAssertTrue(fm.fileExists(atPath: link.path))
        XCTAssertEqual(try fm.destinationOfSymbolicLink(atPath: link.path), media.path)
        try? fm.removeItem(at: link)
    }

    func testMakeRomShimSkippedWhenFileNameMatchesSet() throws {
        let media = try makeTempMedia("hotd.zip")
        defer { try? FileManager.default.removeItem(at: media.deletingLastPathComponent()) }

        let launcher = MAMELauncher(executable: "/usr/bin/mame", processLauncher: FakeProcessLauncher())
        XCTAssertNil(launcher.makeRomShim(for: game("hotd", mediaPath: media.path)))
    }

    func testMakeRomShimSkippedWhenFileMissing() {
        let launcher = MAMELauncher(executable: "/usr/bin/mame", processLauncher: FakeProcessLauncher())
        XCTAssertNil(launcher.makeRomShim(for: game("hotd", mediaPath: "/nonexistent/hotd(1).zip")))
    }

    func testLaunchRemovesShimWhenProcessExits() throws {
        let fm = FileManager.default
        let media = try makeTempMedia("hotd(1).zip")
        defer { try? fm.removeItem(at: media.deletingLastPathComponent()) }

        let processLauncher = FakeProcessLauncher()
        let launcher = MAMELauncher(executable: "/usr/bin/mame", processLauncher: processLauncher)
        let game = game("hotd", mediaPath: media.path)

        XCTAssertTrue(launcher.launch(game, lightGuns: false))
        let link = FileManager.default.temporaryDirectory
            .appendingPathComponent("MamerLaunchShims", isDirectory: true)
            .appendingPathComponent("hotd.zip")
        XCTAssertTrue(fm.fileExists(atPath: link.path))

        processLauncher.terminate()

        XCTAssertFalse(fm.fileExists(atPath: link.path))
        // The set-name argument is what MAME resolves through the shim.
        XCTAssertTrue(processLauncher.lastArguments.contains("hotd"))
    }
}
