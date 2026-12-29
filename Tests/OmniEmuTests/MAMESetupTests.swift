import AppKit
import CryptoKit
import XCTest
@testable import OmniEmu

/// A Mach-O header with one run path, as small as they come.
private func program(runPath: String, room: Int) -> Data {
    func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    let text = Data(runPath.utf8)
    let segment = word(0x19) + word(16) + Data(count: 8)
    let command = word(0x8000_001C) + word(UInt32(12 + room)) + word(12) + text + Data(count: room - text.count)
    return word(0xFEED_FACF) + Data(count: 12) + word(2) + Data(count: 12) + segment + command + Data("code".utf8)
}

final class MachORunPathTests: XCTestCase {
    func testReplacesTheRunPathInPlace() {
        var data = program(runPath: "/Library/Frameworks/", room: 28)
        XCTAssertTrue(MachORunPath.replace("/Library/Frameworks/", with: "@executable_path", in: &data))
        XCTAssertEqual(data, program(runPath: "@executable_path", room: 28))
    }

    func testLeavesTheProgramAloneWhenItCannot() {
        let original = program(runPath: "/a", room: 4)
        for (old, new) in [("/b", "/c"), ("/a", "/abc")] {
            var data = original
            XCTAssertFalse(MachORunPath.replace(old, with: new, in: &data))
            XCTAssertEqual(data, original)
        }
        var damaged = Data(original.prefix(50)), text = Data("#!/bin/sh".utf8)
        XCTAssertFalse(MachORunPath.replace("/a", with: "/b", in: &damaged))
        XCTAssertFalse(MachORunPath.replace("/a", with: "/b", in: &text))
    }
}

final class MAMESetupTests: XCTestCase {
    private struct Web: FileDownloading {
        let fs: FakeFS
        let contents: [URL: String]

        func download(_ url: URL, to destination: URL) async -> HTTPResponse {
            guard let body = contents[url] else { return .status(404) }
            fs.write(destination.path, body)
            return .ok(Data())
        }
    }

    private struct Archives: ArchiveExtracting {
        let fs: FakeFS
        func extract(_ archive: URL, to destination: URL) throws {
            fs.addDir(destination.appendingPathComponent("mame0999").path)
            fs.write(destination.appendingPathComponent("mame0999/mame").path, "program")
        }
    }

    private struct Images: DiskImageReading {
        let fs: FakeFS
        func copy(_ path: String, from image: URL, to destination: URL) throws {
            fs.write(destination.appendingPathComponent("SDL3").path, path)
        }
    }

    private struct Paths: LibraryPathRewriting {
        let fs: FakeFS
        func rewrite(_ old: String, to new: String, in executable: URL) throws {
            fs.write(executable.path, "\(old) is \(new)")
        }
    }

    private let fs = FakeFS()
    private let folder = URL(fileURLWithPath: "/support/OmniEmu/MAME", isDirectory: true)
    private let archiveURL = URL(string: "https://mame.example/mame.zip")!
    private let sdlURL = URL(string: "https://sdl.example/sdl.dmg")!

    private func pinned(_ url: URL, _ contents: String) -> PinnedDownload {
        let digest = SHA256.hash(data: Data(contents.utf8)).map { String(format: "%02x", $0) }.joined()
        return PinnedDownload(url: url, sha256: digest, size: 1)
    }

    private func setup(served: [URL: String]? = nil, version: String = "0.999 (mame0999)") -> MAMESetup {
        MAMESetup(
            mame: MAMERelease(
                version: "0.999", archive: pinned(archiveURL, "zip"), folder: "mame0999", libraryFolder: "/Library/SDL",
                sdl: pinned(sdlURL, "dmg"), sdlFramework: "mac/SDL3.framework"
            ),
            files: fs, downloader: Web(fs: fs, contents: served ?? [archiveURL: "zip", sdlURL: "dmg"]),
            archives: Archives(fs: fs), diskImages: Images(fs: fs), libraryPaths: Paths(fs: fs),
            runner: ScriptedProcessRunner.printing(version)
        )
    }

    private func failure(of setup: MAMESetup) async -> String? {
        do {
            try await setup.run(into: folder) { _ in }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func assertNothingLeft(line: UInt = #line) {
        XCTAssertEqual(fs.paths(below: URL(fileURLWithPath: "/support/OmniEmu")), [], line: line)
    }

    func testMakesOneFolderThatNeedsNothingElse() async throws {
        try await setup().run(into: folder) { _ in }
        XCTAssertEqual(fs.string(atPath: "/support/OmniEmu/MAME/mame"), "/Library/SDL is @executable_path/Frameworks")
        XCTAssertEqual(fs.string(atPath: "/support/OmniEmu/MAME/Frameworks/SDL3.framework/SDL3"), "mac/SDL3.framework")
        XCTAssertFalse(fs.fileExists(atPath: "/support/OmniEmu/.mame-incoming"))
    }

    /// Guns must work in every game, so only a build without the iohid input
    /// comes with a warning.
    func testOnlyTheStandardBuildWarnsAboutLightGuns() {
        XCTAssertNil(MAMERelease.appleSilicon.limitation)
        XCTAssertEqual(MAMERelease.intel.limitation?.contains("iohid"), true)
        XCTAssertEqual(setup().release.limitation, nil)
    }

    func testUsesNoOtherFileThanTheExpectedOne() async {
        for served in [[archiveURL: "evil", sdlURL: "dmg"], [archiveURL: "zip", sdlURL: "evil"]] {
            let reason = await failure(of: setup(served: served))
            XCTAssertTrue(reason?.contains("not the expected file") ?? false)
            assertNothingLeft()
        }
    }

    func testFailedDownloadsNameTheSite() async {
        let reason = await failure(of: setup(served: [archiveURL: "zip"]))
        XCTAssertEqual(reason, "HTTP 404 from sdl.example")
        assertNothingLeft()
    }

    func testACopyThatDoesNotStartIsNotKept() async {
        let reason = await failure(of: setup(version: ""))
        XCTAssertTrue(reason?.contains("does not start") ?? false)
        assertNothingLeft()
    }

    func testNeverReplacesAFolderThatMayHoldRoms() async {
        fs.write("/support/OmniEmu/MAME/roms/pong.zip", "rom")
        fs.addDir(folder.path)
        let reason = await failure(of: setup())
        XCTAssertTrue(reason?.contains(folder.path) ?? false)
        XCTAssertEqual(fs.string(atPath: "/support/OmniEmu/MAME/roms/pong.zip"), "rom")
    }

    func testDiskImagesAreDetachedEvenWhenTheCopyFails() {
        let runner = ScriptedProcessRunner.printing("")
        let reader = DiskImageReaderImpl(runner: runner, files: fs)
        XCTAssertThrowsError(try reader.copy("missing", from: URL(fileURLWithPath: "/a/sdl.dmg"), to: folder))
        XCTAssertEqual(runner.requests.map { $0.arguments[0] }, ["attach", "detach"])
    }

    func testTheProgramIsSignedAnewAfterItsPathsChange() throws {
        let runner = ScriptedProcessRunner.printing("")
        let rewriter = LibraryPathRewriterImpl(files: fs, runner: runner)
        let file = URL(fileURLWithPath: "/a/mame")
        try fs.writeData(program(runPath: "/old", room: 12), to: file, options: [])
        XCTAssertThrowsError(try rewriter.rewrite("/other", to: "/new", in: file))
        XCTAssertEqual(runner.requests, [])
        try rewriter.rewrite("/old", to: "/new", in: file)
        XCTAssertEqual(try fs.readData(from: file), program(runPath: "/new", room: 12))
        XCTAssertEqual(runner.requests.map(\.arguments), [["--force", "--sign", "-", "/a/mame"]])
    }
}

@MainActor
final class EmulatorInstallerTests: XCTestCase {
    private struct Setup: EmulatorSetup {
        let release = EmulatorRelease(name: "MAME 1", downloadSize: 1_000_000)
        let fs: FakeFS
        var fails = false

        func run(into folder: URL, report: @escaping @Sendable (String) -> Void) async throws {
            if fails { throw EmulatorInstallError("offline") }
            fs.write(folder.appendingPathComponent("mame").path, "")
        }
    }

    private let fs = FakeFS()

    private func installer(fails: Bool = false) -> EmulatorInstallerImpl {
        EmulatorInstallerImpl(
            backendID: BackendID.mame, setup: Setup(fs: fs, fails: fails),
            folder: URL(fileURLWithPath: "/fake-fs/home/Library/Application Support/OmniEmu/MAME"), executableName: "mame", files: fs
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testTellsWhenTheCopyIsReadyAndFindsItAgain() async throws {
        let installer = installer()
        var ready = 0
        installer.onInstalled = { ready += 1 }
        XCTAssertEqual(installer.state, .missing)
        installer.install()
        XCTAssertEqual(installer.state, .installing("Starting…"))
        installer.install()
        try await waitUntil { ready == 1 }
        XCTAssertEqual(installer.state, .installed)
        installer.install()
        XCTAssertEqual(ready, 2, "asked to use the copy that is there")
        XCTAssertEqual(EmulatorDetector.config(for: .mame, fs: fs, home: fs.homeDirectory)?.executable, installer.executable)
    }

    func testAFailureIsShownAndCanBeRetried() async throws {
        let installer = installer(fails: true)
        installer.install()
        try await waitUntil { installer.state == .failed("offline") }
        installer.install()
        XCTAssertEqual(installer.state, .installing("Starting…"))
        try await waitUntil { installer.state == .failed("offline") }
    }

    func testTheOfferFollowsTheState() {
        let release = EmulatorRelease(name: "MAME 1", downloadSize: 1_000_000, limitation: "No guns.")
        func offer(_ state: EmulatorInstallState, inUse: Bool = false) -> EmulatorInstallOffer {
            EmulatorInstallOffer(release: release, state: state, isInUse: inUse)
        }
        XCTAssertEqual(offer(.missing).button, "Set Up MAME 1")
        XCTAssertTrue(offer(.missing).text.contains("No guns."))
        XCTAssertTrue(offer(.installing("Unpacking…")).isBusy)
        XCTAssertNil(offer(.installing("Unpacking…")).button)
        XCTAssertEqual(offer(.failed("offline")).button, "Try Again")
        XCTAssertEqual(offer(.installed).button, "Use OmniEmu's Own")
        XCTAssertNil(offer(.installed, inUse: true).button)
    }

    func testTheSettingsOfferItForTheEmulatorShown() {
        let draft = PlatformsDraft(application: ConfigSurroundings.fixture.application)
        let mame = EmulatorConfig(id: BackendID.mame, displayName: "MAME", executable: "/gone/mame")
        draft.load(platforms: [PlatformConfig(key: "arcade")], emulators: [mame], picks: [:])
        let view = PlatformEmulatorView(draft: draft) {}
        view.reload()
        XCTAssertTrue(view.installView.isHidden)
        let installer = installer()
        view.installers = EmulatorInstallerCatalog(all: [installer])
        XCTAssertFalse(view.installView.isHidden)
        view.installView.button.performClick(nil)
        XCTAssertEqual(installer.state, .installing("Starting…"))
        XCTAssertTrue(view.installView.button.isHidden)
    }

    func testTheCopyReplacesOnlyTheProgramOfAnEmulatorSetUpBefore() {
        var config = AppConfig(
            emulators: [EmulatorConfig(id: BackendID.mame, displayName: "Mine", executable: "/gone/mame", extraArgs: ["-x"])],
            disabledEmulatorIDs: [], cabinetScreenIndex: 0, downloadArtwork: false, thumbnailSystems: [:],
            recoil: nil, sindenBorder: nil, paths: .fixture, configDirectory: AppPaths.fixture.supportDirectory
        )
        let own = EmulatorConfig(
            id: BackendID.mame, displayName: "MAME", executable: "/own/mame", mediaDirectories: [MediaDirectoryConfig(path: "/own/roms")]
        )
        config.use(own)
        XCTAssertEqual(config.emulators.map(\.executable), ["/own/mame"])
        XCTAssertEqual(config.emulators.map(\.displayName), ["Mine"])
        XCTAssertEqual(config.emulators[0].extraArgs, ["-x"])

        config.emulators = []
        config.disabledEmulatorIDs = [BackendID.mame]
        config.use(own)
        XCTAssertEqual(config.disabledEmulatorIDs, [])
        XCTAssertEqual(config.platforms, [PlatformConfig(key: "arcade", gameDirectories: ["/own/roms"])])
    }
}
