import Foundation
import PlayerControl

/// What the player was asked to run, from its command line.
public struct PlayerOptions: Equatable, Sendable {
    public enum ParseError: LocalizedError, Equatable {
        case missing(String)
        case missingValue(String)
        case unknown(String)
        case malformed(String)

        public var errorDescription: String? {
            switch self {
            case .missing(let option): "\(option) is required"
            case .missingValue(let option): "\(option) needs a value"
            case .unknown(let argument): "unknown argument \(argument)"
            case .malformed(let argument): "cannot understand \(argument)"
            }
        }
    }

    public static let usage = """
        usage: MamerPlayer --core <core.dylib> --game <file>
                           [--saves <directory>] [--states <directory>] [--system <directory>]
                           [--device <port>=<libretro device>]... [--option <key>=<value>]...
                           [--guns] [--zapper] [--gun-start-is-b] [--short-saves] [--resume] [--windowed]
        """

    public var core: URL
    public var game: URL
    /// Where battery saves live.
    public var savesDirectory: URL
    /// Where cores look for BIOS files.
    public var systemDirectory: URL
    public var windowed: Bool
    /// Where save states live.
    public var statesDirectory: URL
    /// What is plugged into the console's ports, by libretro device id;
    /// ports not listed keep the core's default, a pad.
    public var devices: [UInt32: UInt32] = [:]
    /// Core options that differ from the core's defaults.
    public var coreOptions: [String: String] = [:]
    /// Play with light guns (or the mouse, without any).
    public var usesGuns = false
    /// The guns stand in for NES Zappers: the pad has the Start button, and
    /// the trigger closes only for a moment.
    public var gunsAreZappers = false
    /// The console's gun has no Start button; games take its B button for it.
    public var gunStartIsB = false
    /// The core claims room for the largest save until it has seen which
    /// kind the game uses, so a shorter save is not a damaged one.
    public var allowsShortSaves = false
    /// Continue from the suspended state.
    public var resumes = false

    public var stateFiles: PlayerStateFiles { PlayerStateFiles(directory: statesDirectory, game: game) }

    /// `arguments` excludes the executable; `support` holds the default
    /// directories.
    public init(arguments: [String], support: URL) throws {
        var paths: [String: URL] = [:]
        var windowed = false
        var remaining = arguments[...]
        while let argument = remaining.popFirst() {
            switch argument {
            case "--core", "--game", "--saves", "--states", "--system":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                paths[argument] = URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
            case "--device", "--option":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                guard pair.count == 2 else { throw ParseError.malformed("\(argument) \(value)") }
                if argument == "--option" {
                    coreOptions[pair[0]] = pair[1]
                } else if let port = UInt32(pair[0]), let device = UInt32(pair[1]) {
                    devices[port] = device
                } else {
                    throw ParseError.malformed("\(argument) \(value)")
                }
            case "--guns": usesGuns = true
            case "--zapper": gunsAreZappers = true
            case "--gun-start-is-b": gunStartIsB = true
            case "--short-saves": allowsShortSaves = true
            case "--resume": resumes = true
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
        statesDirectory = paths["--states"] ?? support.appendingPathComponent("States", isDirectory: true)
        systemDirectory = paths["--system"] ?? support.appendingPathComponent("System", isDirectory: true)
    }
}
