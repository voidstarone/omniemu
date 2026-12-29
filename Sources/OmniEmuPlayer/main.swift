import AppKit
import FileAccess
import GameContents
import GameController
import GunIdentity
import LibretroPlayerLib
import PlayerControl

// Plays one game in one libretro core, then exits. OmniEmu starts it as a
// separate process so a crashing core cannot take the library down with it,
// and shows what it draws in a window of its own.

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("OmniEmuPlayer: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

let disk = FileSystemImpl()

do {
    if let question = try CoreQuestion(arguments: Array(CommandLine.arguments.dropFirst())) {
        try question.answer(disk: disk, unpacker: GameArchiveUnpackerImpl()) { print($0) }
        exit(EXIT_SUCCESS)
    }
} catch {
    fail(error.localizedDescription)
}

let support = disk.applicationSupportDirectory
    .appendingPathComponent("OmniEmu/Player", isDirectory: true)

var options: PlayerOptions
do {
    options = try PlayerOptions(arguments: Array(CommandLine.arguments.dropFirst()), support: support)
} catch {
    fail("\(error.localizedDescription)\n\(PlayerOptions.usage)")
}

private let host = HostConnectionImpl(input: .standardInput, output: .standardOutput, log: .standardError)

/// For what the user has to know: OmniEmu shows it. The right half of a
/// linked game keeps quiet, as the left one has the same reason.
@MainActor
private func fail(showing reason: String) -> Never {
    if options.linked?.follows != true { host.report(.failed(title: options.title, reason: reason)) }
    fail(reason)
}

let app = NSApplication.shared
let isFollower = options.linked?.follows ?? false

/// Started first, so that both boards start up at the same time.
var follower: PlayerFollowing?
if options.linked != nil, !isFollower, let executable = Bundle.main.executableURL {
    do {
        guard let port = PortFinderImpl().freePort() else { throw POSIXError(.EADDRNOTAVAIL) }
        options.connect(through: port)
        follower = try FollowingPlayerImpl(
            executable: executable,
            arguments: CommandLine.arguments.dropFirst() + LinkedPlay.followerArguments(port: port)
        )
    } catch {
        fail(showing: "cannot start the second board: \(error.localizedDescription)")
    }
}

private let cabinetImages = CabinetImageLoaderImpl(bundle: .main)
private let cabinet = options.cabinet.flatMap { framing in
    cabinetImages.image(named: framing.art.name).map { (framing: framing, image: $0) }
}

// OmniEmu is the app in front, and pads must work all the same.
GCController.shouldMonitorBackgroundEvents = true

private let leaderClock = LeaderClockImpl()
let player: GamePlayer
do {
    let settings = PlayerSettingsImpl(
        console: options.console, game: options.game.lastPathComponent, inCabinet: options.cabinet != nil, defaults: .standard
    )
    if let speed = options.speedControl?.coreOptions(for: settings.speed) { options.coreOptions.merge(speed) { $1 } }
    let devices = DeviceInput(
        gamepads: GamepadInput(), layouts: options.inputLayouts, playerCount: options.playerCount,
        takesMouse: !options.usesGuns, keyboard: options.keyboard, settings: settings,
        hardware: DeviceWatcherImpl(lister: InputListerImpl(ignoring: PhysicalGunIdentity.isGun)), mice: options.mice
    )
    if options.multitaps?.isOff == false {
        devices.waitForPads()
        options.plugMultitaps(upTo: devices.lastPlayer)
    }
    let session = try LibretroSession(
        options: options, disk: disk, unpacker: GameArchiveUnpackerImpl(),
        launchFiles: options.launchFiles?.maker(disk: disk, archives: ZipDirectoryReaderImpl())
    )
    player = GamePlayer(
        session: session,
        options: options,
        settings: settings,
        states: StateKeeper(
            session: session, store: SaveStateStore(files: options.stateFiles, disk: disk), resumes: options.resumes
        ),
        screen: try GameScreen(renderer: try MetalRenderer(cabinet: cabinet), seat: options.seat, sharing: LayerSharingImpl()),
        host: host,
        audio: AudioOutput(notifications: .default, pan: options.seat.pan),
        devices: devices,
        guns: options.usesGuns ? GunInput(layouts: options.gunLayouts) : nil,
        clock: isFollower ? leaderClock : DisplayClockImpl { NSScreen.screens },
        follower: follower,
        makeCommands: { onCommand in
            PlayerCommandReceiver(
                pid: ProcessInfo.processInfo.processIdentifier, center: .default(), onCommand: onCommand
            )
        }
    )
} catch {
    follower?.stop()
    fail(showing: error.localizedDescription)
}

let delegate = PlayerAppDelegate(player: player, app: app, process: .processInfo) {
    guard isFollower else { return await host.listen { player.receive($0) } }
    await LeadingPlayer(input: .standardInput).listen { message in
        if case .run(let frames, let speed) = message {
            leaderClock.run(frames: frames, speed: speed)
        } else {
            player.follow(message)
        }
    }
}
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
