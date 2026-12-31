import Foundation

/// Finds the pads an emulator would see.
protocol PadFinder: Sendable {
    /// In the order the emulator's SDL lists them. Blocking, but short
    /// (a fraction of a second); empty when they cannot be listed.
    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad]
}

/// What the environment of an emulator's SDL depends on.
struct PadListerEnvironment: Sendable {
    /// OmniEmu's own, which the emulators inherit.
    let inherited: [String: String]
    let wiiRemotes: WiiRemoteFinder
}

/// Runs the bundled `pad-lister` on the emulator's own SDL library, in the
/// environment the emulator will be launched with.
struct PadFinderImpl: PadFinder {
    private let runner: ProcessRunner
    private let fs: FileSystem & SymbolicLinking
    private let helper: URL?
    private let systemPads: PadFinder
    private let environment: PadListerEnvironment

    init(
        runner: ProcessRunner,
        fs: FileSystem & SymbolicLinking,
        helper: URL?,
        systemPads: PadFinder,
        environment: PadListerEnvironment
    ) {
        self.runner = runner
        self.fs = fs
        self.helper = helper
        self.systemPads = systemPads
        self.environment = environment
    }

    private static let timeout: TimeInterval = 5

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
        // Any SDL knows serial numbers the system does not, so one that is
        // there is asked even for an emulator that does without.
        let library = Self.libraryCandidates(executable: executable, links: fs).first { fs.fileExists(atPath: $0) }
        if library == nil, !emulator.usesSDL {
            return systemPads.pads(seenBy: emulator, executable: executable)
        }
        guard let helper, fs.isExecutableFile(atPath: helper.path) else {
            NSLog("OmniEmu: pad-lister not found next to the OmniEmu executable")
            return []
        }
        guard let library else {
            NSLog("OmniEmu: no SDL library found for %@", executable)
            return []
        }
        for arguments in Self.launches(of: helper, on: library, for: emulator, in: environment) {
            let result = try? runner.run(ProcessRequest(
                executable: "/usr/bin/env", arguments: arguments, timeout: Self.timeout
            ))
            if let result, result.succeeded,
               let pads = try? JSONDecoder().decode([ConnectedPad].self, from: result.output) {
                return pads
            }
        }
        NSLog("OmniEmu: could not list the pads %@ sees", executable)
        return []
    }

    /// Arguments for `env` that run the helper. The library is for one
    /// processor type or both: this Mac's own comes first, then Intel.
    static func launches(of helper: URL, on library: String, for emulator: PadEmulator, in own: PadListerEnvironment, options: [String] = []) -> [[String]] {
        let environment = emulator.environment(own.inherited)
        let assignments = ProcessGameLauncher.gamepadEnvironment(
            base: emulator.readsWiiRemotes ? SDLWiiRemote.environment(base: environment, finder: own.wiiRemotes) : environment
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
    static func libraryCandidates(executable: String, links: SymbolicLinking) -> [String] {
        let folder = links.resolvingSymbolicLinks(in: URL(fileURLWithPath: (executable as NSString).expandingTildeInPath))
            .deletingLastPathComponent()
        return [
            folder.deletingLastPathComponent().appendingPathComponent("Frameworks/libSDL3.0.dylib").path,
            folder.appendingPathComponent("libSDL3.0.dylib").path,
            "/opt/homebrew/lib/libSDL3.0.dylib",
            "/usr/local/lib/libSDL3.0.dylib",
        ] + ["DuckStation", "RPCS3", "PCSX2"].map { "/Applications/\($0).app/Contents/Frameworks/libSDL3.0.dylib" }
    }
}
