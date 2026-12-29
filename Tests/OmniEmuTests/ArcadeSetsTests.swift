import XCTest
@testable import OmniEmu

@MainActor
final class ArcadeSetsTests: XCTestCase {
    private nonisolated static let xml = """
        <?xml version="1.0"?>
        <mame build="0.289">
        <machine name="hotd" sourcefile="sega/model2.cpp"><description>The House of the Dead</description>
        <year>1997</year><manufacturer>Sega</manufacturer>
        <input players="2"><control type="lightgun" player="1" buttons="1"/></input><driver status="good"/></machine>
        </mame>
        """

    /// A player whose core answers like MAME.
    private func answering(onto disk: FileWriting) -> ScriptedProcessRunner {
        ScriptedProcessRunner { request in
            let text = request.arguments.last == "version" ? "0.289 (cc989eb6)" : Self.xml
            guard case .file(let url) = request.output else {
                return ProcessResult(terminationStatus: 0, output: Data(text.utf8))
            }
            try disk.put(Data(text.utf8), at: url)
            return ProcessResult(terminationStatus: 0, outputByteCount: text.utf8.count)
        }
    }

    private func source(core: URL, paths: AppPaths, disk: FileSystem, runner: ProcessRunner) -> CoreArcadeSetsImpl {
        let asked = CoreMAMERunnerImpl(player: "/app/OmniEmuPlayer", runner: runner)
        let version = MAMEVersionResolver(runner: asked)
        return CoreArcadeSetsImpl(
            core: core, files: disk,
            metadata: MAMEMetadataStore(executable: core.path, paths: paths, fs: disk, runner: asked, versionResolver: version),
            catver: MAMECatverStore(
                executable: core.path, paths: paths, fs: disk, allowDownload: false, http: OfflineNetwork(), versionResolver: version
            )
        )
    }

    func testTheCoreTellsItsMachinesOnceItIsHere() async throws {
        // The list is parsed straight off the disk, so this one is real.
        let disk = RealDisk.files
        let runner = answering(onto: disk)
        let folder = disk.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? disk.removeItem(at: folder) }
        let paths = AppPaths(supportDirectory: folder, cacheDirectory: folder)
        let core = folder.appendingPathComponent("mame_libretro.dylib", isDirectory: false)
        let source = source(core: core, paths: paths, disk: disk, runner: runner)
        let before = await source.sets()
        XCTAssertTrue(before.machines.isEmpty)
        XCTAssertEqual(runner.requests, [])

        try disk.createDirectory(at: folder, withIntermediateDirectories: true)
        try disk.writeData(Data(), to: core, options: [])
        let sets = await source.sets()
        XCTAssertEqual(sets.machines["hotd"]?.description, "The House of the Dead")
        XCTAssertEqual(sets.machines["hotd"]?.lightgun, true)
        XCTAssertEqual(runner.requests.map(\.executable), ["/app/OmniEmuPlayer", "/app/OmniEmuPlayer"])
        XCTAssertEqual(runner.requests.map(\.arguments), ["version", "machines"].map {
            ["--core", core.path, "--ask", $0]
        })

        // Its answer serves without it, too.
        let stored = await StoredArcadeSetsImpl(cacheDirectory: folder, files: disk).sets()
        XCTAssertEqual(stored.machines.keys.sorted(), ["hotd"])
    }

    func testTheRunnerPassesOnlyWhatACoreAnswers() {
        let runner = ScriptedProcessRunner.printing("")
        XCTAssertThrowsError(try CoreMAMERunnerImpl(player: "/p", runner: runner).run(
            ProcessRequest(executable: "/c", arguments: ["megadriv", "-listsoftware"], timeout: 1)
        ))
        XCTAssertEqual(runner.requests, [])
    }

    func testNewestStoredListIsFirst() {
        let disk = FakeFS()
        for name in ["machines-0.99-v5.json", "machines-0.289-v5.json", "machines-0.300-v4.json", "catver-0.289.json"] {
            disk.write("/c/\(name)", "[]")
        }
        XCTAssertEqual(
            MAMEMetadataStore.machineLists(in: URL(fileURLWithPath: "/c", isDirectory: true), files: disk).map(\.version), ["0.289", "0.99"]
        )
    }

    func testTheArrivalOfACoreIsNoticedOnce() {
        let cores = FakeSetupCores()
        var arrived: [String] = []
        CoreArrivalsImpl(cores: cores, systems: LibretroSystem.all.filter { $0.arcade != nil }) { arrived.append($0) }.watch()
        cores.install(.nestopia)
        cores.finish(.nestopia)
        cores.install(.mame)
        cores.failures = ["mame": "offline"]
        cores.finish(.mame)
        XCTAssertEqual(arrived, [], "not here yet")
        cores.failures = [:]
        cores.install(.mame)
        cores.finish(.mame)
        cores.install(.snes9x)
        XCTAssertEqual(arrived, ["arcade"])
    }
}
