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

    init(
        runner: ProcessRunner = ProcessRunnerImpl(),
        fs: FileSystem = DefaultFileSystem(),
        helper: URL? = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("pad-lister")
    ) {
        self.runner = runner
        self.fs = fs
        self.helper = helper
    }

    private static let timeout: TimeInterval = 5

    func pads(seenBy emulator: PadEmulator, executable: String) -> [ConnectedPad] {
        guard let helper, fs.isExecutableFile(atPath: helper.path) else {
            NSLog("Mamer: pad-lister not found next to the Mamer executable")
            return []
        }
        guard let library = Self.libraryCandidates(executable: executable).first(where: { fs.fileExists(atPath: $0) }) else {
            NSLog("Mamer: no SDL library found for %@", executable)
            return []
        }
        let environment = ProcessGameLauncher.gamepadEnvironment(
            base: emulator.environment(ProcessInfo.processInfo.environment)
        )
        let assignments = environment
            .filter { $0.key.hasPrefix("SDL_") }
            .map { "\($0.key)=\($0.value)" }
            .sorted()
        // The library is for one processor type or both: try this Mac's
        // own first, then Intel.
        for launch in [[helper.path], ["/usr/bin/arch", "-x86_64", helper.path]] {
            let result = try? runner.run(ProcessRequest(
                executable: "/usr/bin/env",
                arguments: assignments + launch + [library],
                timeout: Self.timeout
            ))
            if let result, result.succeeded,
               let pads = try? JSONDecoder().decode([ConnectedPad].self, from: result.output) {
                return pads
            }
        }
        NSLog("Mamer: could not list the pads %@ sees", executable)
        return []
    }

    /// Where an emulator's SDL can be: in its app bundle, beside it, or
    /// installed by Homebrew.
    static func libraryCandidates(executable: String) -> [String] {
        let folder = URL(fileURLWithPath: (executable as NSString).expandingTildeInPath)
            .resolvingSymlinksInPath().deletingLastPathComponent()
        return [
            folder.deletingLastPathComponent().appendingPathComponent("Frameworks/libSDL3.0.dylib").path,
            folder.appendingPathComponent("libSDL3.0.dylib").path,
            "/opt/homebrew/lib/libSDL3.0.dylib",
            "/usr/local/lib/libSDL3.0.dylib",
        ]
    }
}
