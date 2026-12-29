import Foundation

/// OmniEmu's own folders for each console, inside the storage folder the user
/// can choose: `PlayStation/games` and `PlayStation/support`, the latter for
/// BIOS and similar files. The only place that knows this layout.
///
/// Folders the user added are never arranged like this; they stay as they
/// are.
struct ConsoleStorage: Equatable, Sendable {
    let root: URL

    init(root: URL) {
        self.root = root
    }

    init(paths: AppPaths) {
        self.init(root: paths.supportDirectory)
    }

    /// Where a console's games go unless the user chose another folder.
    func games(of consoleKey: String) -> URL {
        folder(of: consoleKey).appendingPathComponent("games", isDirectory: true)
    }

    func support(of consoleKey: String) -> URL {
        folder(of: consoleKey).appendingPathComponent("support", isDirectory: true)
    }

    private func folder(of consoleKey: String) -> URL {
        root.appendingPathComponent(Self.folderName(of: consoleKey), isDirectory: true)
    }

    /// The same in every language and region: these names are on disk.
    /// Consoles the catalog does not know go by their key, which the user
    /// may have typed.
    static func folderName(of consoleKey: String) -> String {
        guard !ConsoleCatalog.isKnown(consoleKey) else {
            return ConsoleCatalog.console(forKey: consoleKey).title
        }
        let separators: Set<Character> = ["/", ":", "\\"]
        let name = String(consoleKey.map { separators.contains($0) ? "-" : $0 })
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return taken.contains(name.lowercased()) || name.isEmpty ? "\(name) (console)" : name
    }

    /// In lower case, as most disks do not tell the cases apart: what else
    /// lies in the storage folder, and the known consoles' folders.
    private static let taken = Set(ConsoleCatalog.all.map { $0.title.lowercased() }).union([
        "artwork", "artwork-custom", "dos", "ini", "local games", "mame", "player", "plugins", "recovered game files",
        "retroarch-launch",
    ])
}
