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
        usage: OmniEmuPlayer --core <core.dylib> --game <file>
                           [--saves <directory>] [--states <directory>] [--system <directory>]
                           [--device <port>=<libretro device>]... [--option <key>=<value>]...
                           [--console <key>] [--title <name>] [--players <number>]
                           [--set <arcade set> [--set-folder <directory>]... [--set-disc]] [--coins <number>] [--coin-delay <seconds>] [--coin-price <text>] [--coin-switches <number>] [--marquee <text>]
                           [--guns] [\(GunKind.flagged.compactMap(\.flag).joined(separator: " | "))]
                           [--gun-button <gun>:<action>=<buttons>]...
                           [--input <player>:<keyboard | pad-kind>:<control>=<sources>;...]...
                           [\(MouseOption.name) <player>:<maker>-<model>-<place>-<serial>]...
                           [\(MultitapPlug.option) <\(MultitapPlug.off) | first player:<port>=<libretro device>;<key>=<value>;...>]...
                           [--short-saves] [--resume]
                           [\(KeyboardRole.option) <\(KeyboardRole.allCases.map(\.rawValue).joined(separator: " | "))>]
                           [\(StateSupport.option) <\(StateSupport.allCases.map(\.rawValue).joined(separator: " | "))>]
                           [\(SpeedControl.option) <\(SpeedControl.allCases.map(\.rawValue).joined(separator: " | "))>]
                           [\(ScreenControl.option) <\(ScreenControl.allCases.map(\.rawValue).joined(separator: " | "))>]
                           [\(CaptureKind.allCases.map(\.option).joined(separator: " | ")) <automatic | device:<id>>]...
                           [\(PerformanceTuning.option) <\(PerformanceTuning.all.map(\.name).joined(separator: " | "))>]
                           [\(DiscSet.option) <name>] [\(DiscSet.discOption) <number>=<file>]...
                           [\(DiscActivityKind.option) <\(DiscActivityKind.allCases.map(\.rawValue).joined(separator: " | "))>]
                           [\(LaunchFileKind.option) <\(LaunchFileKind.allCases.map(\.rawValue).joined(separator: " | "))>]
                           [--cabinet <\(CabinetArts.all.map(\.name).joined(separator: " | "))>]
                           [\(BoardLinks.all.map { "\($0.option) \($0.usage)" }.joined(separator: " | ")) [--link-port <port> --follow]]
               OmniEmuPlayer --core <core.dylib> \(CoreQuestion.option) <\(CoreQuestion.Topic.allCases.map(\.rawValue).joined(separator: " | "))>
        """

    public var core: URL
    public var game: URL
    /// Where battery saves live.
    public var savesDirectory: URL
    /// Where cores look for BIOS files.
    public var systemDirectory: URL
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
    /// What the players' pads and keyboards do, where it is not the usual.
    public var inputLayouts: [PlayerInputLayout] = []
    /// The mice players have to themselves, counted from 1.
    public var mice: [Int: MouseID] = [:]
    /// How many can play at once; two boards take one each.
    public var playerCount: Int { linked == nil ? givenPlayerCount : 2 }
    private var givenPlayerCount = 1
    /// Nil for a console that takes everyone as it is.
    public private(set) var multitaps: Multitaps?
    /// The core claims room for the largest save until it has seen which
    /// kind the game uses, so a shorter save is not a damaged one.
    public var allowsShortSaves = false
    /// The arcade set `game` is, for a core that finds games by set name.
    public var arcadeSet: ArcadeSet?
    /// What has to be made for the core to open the game; nil when it does so
    /// by itself.
    public var launchFiles: LaunchFileKind?
    /// What the keyboard and mouse are to the game.
    public var keyboard = KeyboardRole.gamepad
    /// When the core can save states.
    public var stateSupport = StateSupport.always
    /// How to set the computer's speed; nil for a console, which has one.
    public var speedControl: SpeedControl?
    /// How the core is told which screens to show; nil for a console with one.
    public var screenControl: ScreenControl?
    /// What the console hears and sees with; none for one that does not.
    public var capture: [CaptureKind: CaptureSource] = [:]
    /// What the performance presets change; nil for a core without any.
    public private(set) var performance: PerformanceTuning?
    /// What all discs of the game go by; nil for a game on one disc.
    public var discSet: String?
    /// Those that can be put in while the game runs, by number.
    public var discs: [Int: URL] = [:]
    /// The number of the one the game starts from.
    public var firstDisc: Int { discs.first { $0.value == game }?.key ?? 1 }
    /// How to tell from the core's states what the disc drive does; nil where
    /// that is not known.
    public var discActivity: DiscActivityKind?
    /// Coins to insert once the game has started.
    public var coins = 0
    /// Seconds before the first one.
    public var coinDelay = CoinInserter.bootDelay
    /// What a cabinet's coin slots say one costs.
    public var coinPrice: String?
    /// The game is played by two, each at a board and half a screen of their
    /// own, with the boards linked.
    public var linked: LinkedPlay?
    public var seat: PlayerSeat { linked.map { $0.follows ? .right : .left } ?? .sole }
    /// The cabinet drawn around the game, if any.
    public var cabinet: (any CabinetFraming)? { cabinetName.flatMap(CabinetArts.art)?.framing(for: seat, coinSlots: coinSlotCount) }
    /// One per player, but none that the board has no switch for.
    private var coinSlotCount: Int { min(playerCount, coinSwitches ?? playerCount) }
    /// How many the board has; nil when that is not known.
    private var coinSwitches: Int?
    private var cabinetName: String?
    /// The words on its marquee.
    public var marqueeText = MarqueePlace.usualText
    /// The console played on, which picture settings are kept for.
    public var console = ""
    /// The game's name, where its file does not tell it.
    private var givenTitle: String?
    public var title: String { givenTitle ?? game.deletingPathExtension().lastPathComponent }
    /// Continue from the suspended state.
    public var resumes = false

    public var stateFiles: PlayerStateFiles { PlayerStateFiles(directory: statesDirectory, game: game, discSet: discSet) }

    /// Where the timers are kept that the game may use.
    public var timerFiles: [RunTimerPlace: URL] {
        var files = [RunTimerPlace.disc(firstDisc): stateFiles.timer]
        for (number, disc) in discs { files[.disc(number)] = PlayerStateFiles(directory: statesDirectory, game: disc).timer }
        files[.allDiscs] = stateFiles.sharedTimer
        return files
    }

    /// `arguments` excludes the executable; `support` holds the default
    /// directories.
    public init(arguments: [String], support: URL) throws {
        var paths: [String: URL] = [:]
        var gunButtons: [Int: [GunButtonLayout.Action: [Int]]] = [:]
        var setName: String?
        var setFolders: [URL] = []
        var startsDisc = false
        var link: (any BoardLink)?
        var linkPort: UInt16?
        var follows = false
        var plugs: [MultitapPlug] = []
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
            case "--set-disc": startsDisc = true
            case "--coins":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let number = Int(value), number >= 0 else { throw ParseError.malformed("\(argument) \(value)") }
                coins = number
            case "--players":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let number = Int(value), number > 0 else { throw ParseError.malformed("\(argument) \(value)") }
                givenPlayerCount = number
            case "--console":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                console = value
            case GunButtonsText.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let (gun, action, buttons) = GunButtonLayout.parse(value) else {
                    throw ParseError.malformed("\(argument) \(value)")
                }
                gunButtons[gun, default: [:]][action] = buttons
            case PlayerInputLayout.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let layout = PlayerInputLayout(value) else { throw ParseError.malformed("\(argument) \(value)") }
                inputLayouts.append(layout)
            case MouseOption.name:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let (player, mouse) = MouseOption.parse(value) else { throw ParseError.malformed("\(argument) \(value)") }
                mice[player] = mouse
            case MultitapPlug.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                if value != MultitapPlug.off {
                    guard let plug = MultitapPlug(value) else { throw ParseError.malformed("\(argument) \(value)") }
                    plugs.append(plug)
                }
                multitaps = Multitaps(plugs: plugs)
            case KeyboardRole.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let role = KeyboardRole(rawValue: value) else { throw ParseError.malformed("\(argument) \(value)") }
                keyboard = role
            case StateSupport.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let support = StateSupport(rawValue: value) else { throw ParseError.malformed("\(argument) \(value)") }
                stateSupport = support
            case SpeedControl.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let control = SpeedControl(rawValue: value) else { throw ParseError.malformed("\(argument) \(value)") }
                speedControl = control
            case ScreenControl.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let control = ScreenControl(rawValue: value) else { throw ParseError.malformed("\(argument) \(value)") }
                screenControl = control
            case CaptureKind.microphone.option, CaptureKind.camera.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let source = CaptureSource(value) else { throw ParseError.malformed("\(argument) \(value)") }
                for kind in CaptureKind.allCases where kind.option == argument { capture[kind] = source }
            case DiscSet.discOption:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                let pair = value.split(separator: "=", maxSplits: 1).map(String.init)
                guard pair.count == 2, let number = Int(pair[0]) else { throw ParseError.malformed("\(argument) \(value)") }
                discs[number] = URL(fileURLWithPath: pair[1])
            case PerformanceTuning.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let known = PerformanceTuning.all.first(where: { $0.name == value }) else {
                    throw ParseError.malformed("\(argument) \(value)")
                }
                performance = known
            case DiscSet.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                // It names a file.
                guard !value.isEmpty, !value.contains("/") else { throw ParseError.malformed("\(argument) \(value)") }
                discSet = value
            case DiscActivityKind.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let kind = DiscActivityKind(rawValue: value) else { throw ParseError.malformed("\(argument) \(value)") }
                discActivity = kind
            case LaunchFileKind.option:
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let kind = LaunchFileKind(rawValue: value) else { throw ParseError.malformed("\(argument) \(value)") }
                launchFiles = kind
            case PlayerLanguage.option:
                // For macOS, not for the player.
                guard remaining.popFirst() != nil else { throw ParseError.missingValue(argument) }
            case "--link-port":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let number = UInt16(value) else { throw ParseError.malformed("\(argument) \(value)") }
                linkPort = number
            case "--coin-delay":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let seconds = Double(value), seconds >= 0 else { throw ParseError.malformed("\(argument) \(value)") }
                coinDelay = seconds
            case "--coin-price":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                coinPrice = value
            case "--coin-switches":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard let number = Int(value), number >= 0 else { throw ParseError.malformed("\(argument) \(value)") }
                coinSwitches = number
            case "--marquee":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                marqueeText = value
            case "--follow": follows = true
            case "--cabinet":
                guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                guard CabinetArts.art(named: value) != nil else { throw ParseError.malformed("\(argument) \(value)") }
                cabinetName = value
            case "--short-saves": allowsShortSaves = true
            case "--resume": resumes = true
            default:
                if let type = BoardLinks.type(for: argument) {
                    guard let value = remaining.popFirst() else { throw ParseError.missingValue(argument) }
                    guard let known = type.init(value) else { throw ParseError.malformed("\(argument) \(value)") }
                    link = known
                    continue
                }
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
        arcadeSet = setName.map { ArcadeSet(name: $0, folders: setFolders, startsDisc: startsDisc) }
        savesDirectory = paths["--saves"] ?? support.appendingPathComponent("Saves", isDirectory: true)
        statesDirectory = paths["--states"] ?? support.appendingPathComponent("States", isDirectory: true)
        systemDirectory = paths["--system"] ?? support.appendingPathComponent("System", isDirectory: true)
        guard let link else { return }
        linked = LinkedPlay(link: link, follows: follows)
        if follows {
            // Two boards cannot share one memory.
            savesDirectory.appendPathComponent(BoardSide.right.folder, isDirectory: true)
            statesDirectory.appendPathComponent(BoardSide.right.folder, isDirectory: true)
            guard let linkPort else { throw ParseError.missing("--link-port") }
            connect(through: linkPort)
        }
    }

    /// Gives everyone up to `player` a place on the console; call before the
    /// game starts.
    public mutating func plugMultitaps(upTo player: Int) {
        for plug in multitaps?.plug(upTo: player) ?? [] {
            coreOptions.merge(plug.options) { $1 }
            for (port, device) in plug.devices { devices[UInt32(port)] = UInt32(device) }
        }
    }

    /// Sets the core up for a preset; call last before the game starts. What
    /// was asked for until then the game needs, so presets leave it alone from
    /// now on.
    public mutating func tune(for preset: PerformancePreset) {
        guard let own = performance?.sparing(coreOptions.keys) else { return }
        performance = own
        coreOptions.merge(own.coreOptions(for: preset)) { needed, _ in needed }
    }

    /// Plugs the board's end of the cable in.
    public mutating func connect(through port: UInt16) {
        guard let linked else { return }
        linked.link.connect(&self, side: linked.follows ? .right : .left, port: port)
    }
}

/// How a game on two linked boards is shared out. The left player starts the
/// right one, which then follows it.
public struct LinkedPlay: Equatable, Sendable {
    let link: any BoardLink
    public let follows: Bool

    public static func == (one: LinkedPlay, other: LinkedPlay) -> Bool {
        type(of: one.link) == type(of: other.link) && one.link.text == other.link.text
            && one.follows == other.follows
    }

    /// What turns the left player's arguments into the right one's.
    public static func followerArguments(port: UInt16) -> [String] {
        ["--follow", "--link-port", String(port)]
    }
}
