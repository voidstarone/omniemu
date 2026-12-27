import Foundation

/// Finds the pads an emulator would see.
protocol PadFinder: Sendable {
    /// In the order the emulator's SDL lists them. Blocking, but short
    /// (a fraction of a second); empty when they cannot be listed.
    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad]
}

/// Runs the bundled `pad-lister` on the emulator's own SDL library, in the
/// environment the emulator will be launched with.
struct PadFinderImpl: PadFinder {
    private let runner: ProcessRunner
    private let fs: FileSystem
    private let helper: URL?
    private let systemPads: PadFinder

    init(
        runner: ProcessRunner = ProcessRunnerImpl(),
        fs: FileSystem = DefaultFileSystem(),
        helper: URL? = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("pad-lister"),
        systemPads: PadFinder = SystemPadFinderImpl()
    ) {
        self.runner = runner
        self.fs = fs
        self.helper = helper
        self.systemPads = systemPads
    }

    private static let timeout: TimeInterval = 5

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
        // Any SDL knows serial numbers the system does not, so one that is
        // there is asked even for an emulator that does without.
        let library = Self.libraryCandidates(executable: executable).first { fs.fileExists(atPath: $0) }
        if library == nil, !emulator.usesSDL {
            return systemPads.pads(seenBy: emulator, executable: executable)
        }
        guard let helper, fs.isExecutableFile(atPath: helper.path) else {
            NSLog("Mamer: pad-lister not found next to the Mamer executable")
            return []
        }
        guard let library else {
            NSLog("Mamer: no SDL library found for %@", executable)
            return []
        }
        for arguments in Self.launches(of: helper, on: library, for: emulator) {
            let result = try? runner.run(ProcessRequest(
                executable: "/usr/bin/env", arguments: arguments, timeout: Self.timeout
            ))
            if let result, result.succeeded,
               let pads = try? JSONDecoder().decode([ConnectedPad].self, from: result.output) {
                return pads
            }
        }
        NSLog("Mamer: could not list the pads %@ sees", executable)
        return []
    }

    /// Arguments for `env` that run the helper. The library is for one
    /// processor type or both: this Mac's own comes first, then Intel.
    static func launches(of helper: URL, on library: String, for emulator: PadEmulator, options: [String] = []) -> [[String]] {
        let environment = emulator.environment(ProcessInfo.processInfo.environment)
        let assignments = ProcessGameLauncher.gamepadEnvironment(
            base: emulator.readsWiiRemotes ? SDLWiiRemote.environment(base: environment) : environment
        )
        .filter { $0.key.hasPrefix("SDL_") }
        .map { "\($0.key)=\($0.value)" }
        .sorted()
        return [[helper.path], ["/usr/bin/arch", "-x86_64", helper.path]].map { assignments + $0 + options + [library] }
    }

    /// Where an emulator's SDL can be: in its app bundle, beside it, or
    /// installed by Homebrew. One built into the executable, as Dolphin's
    /// is, cannot be loaded; another emulator's copy then stands in. Pads
    /// have the same names there, though their order means nothing.
    static func libraryCandidates(executable: String) -> [String] {
        let folder = URL(fileURLWithPath: (executable as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath().deletingLastPathComponent()
        return [
            folder.deletingLastPathComponent().appendingPathComponent("Frameworks/libSDL3.0.dylib").path,
            folder.appendingPathComponent("libSDL3.0.dylib").path,
            "/opt/homebrew/lib/libSDL3.0.dylib",
            "/usr/local/lib/libSDL3.0.dylib",
        ] + ["DuckStation", "RPCS3", "PCSX2"].map { "/Applications/\($0).app/Contents/Frameworks/libSDL3.0.dylib" }
    }
}
