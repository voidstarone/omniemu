import Foundation

/// PCSX2 backend: scans directories for PlayStation 2 disc images.
/// Titles come from file names for now; a serial DB lookup can be added
/// later without touching the library UI.
@MainActor
final class PCSX2Provider: EmulatorProvider {
    let id = "pcsx2"
    let displayName: String
    let launcher: GameLauncher

    private let mediaDirectories: [MediaDirectoryConfig]
    private let mediaScanner: MediaScanning

    private static let discExtensions: Set<String> = ["iso", "chd", "cso", "img", "gz"]

    init(config: EmulatorConfig, fs: FileSystem = DefaultFileSystem(), mediaScanner: MediaScanning? = nil) {
        self.displayName = config.displayName
        self.mediaDirectories = config.mediaDirectories
        self.launcher = PCSX2Launcher(executable: config.executable, extraArgs: config.extraArgs, lightgunExtraArgs: config.lightgunExtraArgs)
        self.mediaScanner = mediaScanner ?? MediaScannerImpl(fs: fs)
    }

    func loadGames(completion: @escaping @MainActor ([GameDefinition]) -> Void) {
        // Disc scan is cheap; keep it synchronous on the main actor for now.
        completion(buildGames())
    }

    private func buildGames() -> [GameDefinition] {
        mediaScanner.scan(
            directories: mediaDirectories,
            extensions: Self.discExtensions,
            label: "PCSX2",
            directoryKind: "media"
        ).map { media in
            GameDefinition(
                shortName: media.name,
                title: Self.prettify(media.name),
                year: nil,
                publisher: nil,
                systemKey: "\(id):ps2",
                systemTitle: "PlayStation 2",
                emulatorID: id,
                mediaURL: media.url
            )
        }
    }

    /// "Metal Gear Solid 3 (USA).iso" -> "Metal Gear Solid 3".
    /// Strips browser duplicate suffixes and region tags, turns separators
    /// into spaces, title-cases.
    nonisolated static func prettify(_ raw: String) -> String {
        var name = raw
            .replacingOccurrences(of: "[", with: "(")
            .replacingOccurrences(of: "]", with: ")")
        // Re-downloads append "(1)", "(2)"; strip first so a following
        // region tag still matches.
        while let stripped = GameDefinition.duplicateStripped(name), stripped != name {
            name = stripped
        }
        // Drop trailing region/paren tags like "(USA)".
        name = name.replacingOccurrences(
            of: #"\s*\((USA|Europe|Japan|World|Australia|Asia|Korea|China|Spain|France|Germany|Italy|Russia|Unknown)\)$"#,
            with: "",
            options: .regularExpression
        )
        let words = name
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
        guard !words.isEmpty else { return raw }
        return words
            .map { word in
                if word.allSatisfy(\.isUppercase), word.count <= 4 { return String(word) } // keep "III", "USA"
                return word.prefix(1).uppercased() + word.dropFirst().lowercased()
            }
            .joined(separator: " ")
    }
}
