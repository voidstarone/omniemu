import Foundation

/// What the player was asked to run, from its command line.
public struct PlayerOptions: Equatable, Sendable {
    public enum ParseError: LocalizedError, Equatable {
        case missing(String)
        case missingValue(String)
        case unknown(String)

        public var errorDescription: String? {
            switch self {
            case .missing(let option): "\(option) is required"
            case .missingValue(let option): "\(option) needs a value"
            case .unknown(let argument): "unknown argument \(argument)"
            }
        }
    }

    public static let usage = """
        usage: MamerPlayer --core <core.dylib> --game <file>
                           [--saves <directory>] [--system <directory>] [--windowed]
        """

    public var core: URL
    public var game: URL
    /// Where battery saves live.
    public var savesDirectory: URL
    /// Where cores look for BIOS files.
    public var systemDirectory: URL
    public var windowed: Bool

    /// `arguments` excludes the executable; `support` holds the default
    /// directories.
    public init(arguments: [String], support: URL) throws {
        var paths: [String: URL] = [:]
        var windowed = false
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            switch argument {
            case "--core", "--game", "--saves", "--system":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                paths[argument] = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            case "--windowed":
                windowed = true
            default:
                throw ParseError.unknown(argument)
            }
        }
        guard let core = paths["--core"] else { throw ParseError.missing("--core") }
        guard let game = paths["--game"] else { throw ParseError.missing("--game") }
        self.core = core
        self.game = game
        self.windowed = windowed
        savesDirectory = paths["--saves"] ?? support.appendingPathComponent("Saves", isDirectory: true)
        systemDirectory = paths["--system"] ?? support.appendingPathComponent("System", isDirectory: true)
    }
}
