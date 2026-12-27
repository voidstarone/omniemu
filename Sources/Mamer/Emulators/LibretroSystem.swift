import Foundation

/// A libretro core as libretro's build server names it.
struct LibretroCoreID: Hashable, Sendable {
    /// "nestopia" for nestopia_libretro.dylib.
    let name: String
    let displayName: String

    var fileName: String { "\(name)_libretro.dylib" }
}

/// A console the built-in player runs: its core and its file types.
struct LibretroSystem: Equatable, Sendable {
    let console: ConsoleCatalog.Console
    let core: LibretroCoreID
    let extensions: Set<String>

    static let all: [LibretroSystem] = {
        let gambatte = LibretroCoreID(name: "gambatte", displayName: "Gambatte")
        return [
            make("nes", LibretroCoreID(name: "nestopia", displayName: "Nestopia"), ["nes", "unf", "unif"]),
            make("snes", LibretroCoreID(name: "snes9x", displayName: "Snes9x"), ["sfc", "smc"]),
            // .bin is left out: it is mostly disc tracks.
            make("genesis", LibretroCoreID(name: "genesis_plus_gx", displayName: "Genesis Plus GX"), ["md", "gen", "smd"]),
            make("gb", gambatte, ["gb"]),
            make("gbc", gambatte, ["gbc"]),
        ].compactMap { $0 }
    }()

    /// Console titles come from the catalog, so every backend's games
    /// land in the same sidebar row.
    private static func make(_ consoleKey: String, _ core: LibretroCoreID, _ extensions: Set<String>) -> LibretroSystem? {
        ConsoleCatalog.all.first { $0.key == consoleKey }
            .map { LibretroSystem(console: $0, core: core, extensions: extensions) }
    }

    static func system(forConsoleKey key: String) -> LibretroSystem? {
        all.first { $0.console.key == key }
    }

    static func system(forExtension fileExtension: String) -> LibretroSystem? {
        all.first { $0.extensions.contains(fileExtension.lowercased()) }
    }
}

/// Tells which console a file is a game for. Not tied to an actor: it
/// blocks on disk I/O and runs off the main actor.
protocol LibretroGameIdentifying: Sendable {
    func system(of file: URL) -> LibretroSystem?
}

/// Goes by file type; a zip by its members'.
struct LibretroGameIdentifierImpl: LibretroGameIdentifying {
    var zipReader: ZipDirectoryReading = ZipDirectoryReaderImpl()
    var fileSize: @Sendable (URL) -> UInt64? = { url in
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(UInt64.init)
    }

    func system(of file: URL) -> LibretroSystem? {
        if file.pathExtension.lowercased() == "zip" {
            // The largest match, as the player picks it.
            return (zipReader.members(ofArchive: file) ?? [])
                .sorted { $0.size > $1.size }
                .lazy
                .compactMap { member in
                    member.path.last.flatMap { Self.system(name: $0, size: { member.size }) }
                }
                .first
        }
        return Self.system(name: file.lastPathComponent, size: { fileSize(file) })
    }

    private static func system(name: String, size: () -> UInt64?) -> LibretroSystem? {
        let fileExtension = (name as NSString).pathExtension.lowercased()
        guard let system = LibretroSystem.system(forExtension: fileExtension) else { return nil }
        // .md is also Markdown. Mega Drive dumps are whole kilobytes and
        // far larger than any README.
        if fileExtension == "md" {
            guard let size = size(), size >= 32 * 1024, size.isMultiple(of: 1024) else { return nil }
        }
        return system
    }
}
