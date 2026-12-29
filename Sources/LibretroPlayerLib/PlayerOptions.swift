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
                           [--console <key>] [--title <name>]
                           [--set <arcade set> [--set-folder <directory>]...] [--coins <number>]
                           [--guns] [\(GunKind.flagged.compactMap(\.flag).joined(separator: " | "))]
                           [--gun-button <gun>:<action>=<buttons>]...
                           [--short-saves] [--resume] [--windowed]
               MamerPlayer --core <core.dylib> \(CoreQuestion.option) <\(CoreQuestion.Topic.allCases.map(\.rawValue).joined(separator: " | "))>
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
    /// Which console's guns they stand in for.
    public var gunKind = GunKind.plain
    /// What each gun's buttons do, by gun counted from 1, where it is not
    /// the usual.
    public var gunLayouts: [Int: GunButtonLayout] = [:]
    /// The core claims room for the largest save until it has seen which
    /// kind the game uses, so a shorter save is not a damaged one.
    public var allowsShortSaves = false
    /// The arcade set `game` is, for a core that finds games by set name.
    public var arcadeSet: ArcadeSet?
    /// Coins to insert once the game has started.
    public var coins = 0
    /// The console played on, which picture settings are kept for.
    public var console = ""
    /// The game's name, where its file does not tell it.
    private var givenTitle: String?
    public var title: String { givenTitle ?? game.deletingPathExtension().lastPathComponent }
    /// Continue from the suspended state.
    public var resumes = false

    public var stateFiles: PlayerStateFiles { PlayerStateFiles(directory: statesDirectory, game: game) }

    /// `arguments` excludes the executable; `support` holds the default
    /// directories.
    public init(arguments: [String], support: URL) throws {
        var paths: [String: URL] = [:]
        var windowed = false
        var gunButtons: [Int: [GunButtonLayout.Action: [Int]]] = [:]
        var setName: String?
        var setFolders: [URL] = []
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
            case "--title":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                givenTitle = value
            case "--set":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                setName = value
            case "--set-folder":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                setFolders.append(URL(fileURLWithPath: (value as NSString).expandingTildeInPath, isDirectory: true))
            case "--coins":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let number = Int(value), number >= 0 else { throw ParseError.malformed("\(argument) \(value)") }
                coins = number
            case "--console":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                console = value
            case "--gun-button":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let (gun, action, buttons) = Self.gunButton(value) else {
                    throw ParseError.malformed("\(argument) \(value)")
                }
                gunButtons[gun, default: [:]][action] = buttons
            case PlayerLanguage.option:
                // For macOS, not for the player.
                guard remaining.popFirst() != nil else { throw ParseError.missingValue(argument) }
            case "--short-saves": allowsShortSaves = true
            case "--resume": resumes = true
            case "--windowed":
                windowed = true
            default:
                guard let kind = GunKind.flagged.first(where: { $0.flag == argument }) else {
                    throw ParseError.unknown(argument)
                }
                gunKind = kind
            }
        }
        gunLayouts = gunButtons.mapValues(GunButtonLayout.standard.replacing)
        guard let core = paths["--core"] else { throw ParseError.missing("--core") }
        guard let game = paths["--game"] else { throw ParseError.missing("--game") }
        self.core = core
        self.game = game
        arcadeSet = setName.map { ArcadeSet(name: $0, folders: setFolders) }
        self.windowed = windowed
        savesDirectory = paths["--saves"] ?? support.appendingPathComponent("Saves", isDirectory: true)
        statesDirectory = paths["--states"] ?? support.appendingPathComponent("States", isDirectory: true)
        systemDirectory = paths["--system"] ?? support.appendingPathComponent("System", isDirectory: true)
    }

    /// Reads "1:start=3,4"; no buttons at all leave the action without one.
    private static func gunButton(_ text: String) -> (gun: Int, action: GunButtonLayout.Action, buttons: [Int])? {
        let sides = text.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard sides.count == 2 else { return nil }
        let target = sides[0].split(separator: ":", maxSplits: 1)
        let numbers = sides[1].split(separator: ",")
        let buttons = numbers.compactMap { Int($0) }
        guard target.count == 2, let gun = Int(target[0]), let action = GunButtonLayout.Action(rawValue: String(target[1])),
              buttons.count == numbers.count else { return nil }
        return (gun, action, buttons)
    }
}
