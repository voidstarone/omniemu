import CLibretro
import FileAccess
import Foundation

/// Something OmniEmu wants to know from a core rather than play in it. The
/// answer goes to standard output.
public struct CoreQuestion: Equatable, Sendable {
    public enum Topic: String, CaseIterable, Sendable {
        /// The version the core reports.
        case version
        /// Every machine MAME knows, as its `-listxml` writes them.
        case machines
    }

    public static let option = "--ask"

    public let topic: Topic
    public let core: URL

    /// Nil when `arguments` ask for a game to be played.
    public init?(arguments: [String]) throws {
        guard let position = arguments.firstIndex(of: Self.option) else { return nil }
        func value(after index: Int) -> String? { arguments.indices.contains(index + 1) ? arguments[index + 1] : nil }
        guard let word = value(after: position) else { throw PlayerOptions.ParseError.missingValue(Self.option) }
        guard let topic = Topic(rawValue: word) else { throw PlayerOptions.ParseError.malformed("\(Self.option) \(word)") }
        guard let core = arguments.firstIndex(of: "--core").flatMap(value) else { throw PlayerOptions.ParseError.missing("--core") }
        self.topic = topic
        self.core = URL(fileURLWithPath: core, isDirectory: false)
    }

    /// - Parameter write: takes what is not written by the core itself.
    public func answer(
        disk: FileSystem & FileDescribing & TemporaryDirectoryProviding & SymbolicLinking,
        unpacker: GameArchiveUnpacking,
        write: (String) -> Void
    ) throws {
        switch topic {
        case .version:
            var info = retro_system_info()
            try LibretroCore(opening: core).getSystemInfo(&info)
            write(info.library_version.map { String(cString: $0) } ?? "")
        case .machines:
            let folder = disk.temporaryDirectory
                .appendingPathComponent("OmniEmuPlayer-\(UUID().uuidString)", isDirectory: true)
            try disk.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? disk.removeItem(at: folder) }
            let command = try ArcadeLaunchFiles(disk: disk).command("mame -listxml", in: folder)
            let options = try PlayerOptions(
                arguments: ["--core", core.path, "--game", command.path, "--system", folder.path, "--saves", folder.path],
                support: folder
            )
            do {
                try LibretroSession(options: options, disk: disk, unpacker: unpacker).close()
            } catch LibretroError.gameRejected {
                // It has answered, and has nothing to play.
            }
        }
    }
}
