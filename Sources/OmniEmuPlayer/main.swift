import AppKit
import Clocks
import FileAccess
import GameContents
import GameController
import GunIdentity
import HIDAccess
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
private let uptime = UptimeClockImpl()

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
/// The TV to play on; nil for OmniEmu's window.
private let destination: StreamDestination?
do {
    var arguments = Array(CommandLine.arguments.dropFirst())
    destination = try StreamDestination(takingFrom: &arguments)
    options = try PlayerOptions(arguments: arguments, support: support)
} catch {
    fail("\(error.localizedDescription)\n\(PlayerOptions.usage)")
}

private let window = HostConnectionImpl(input: .standardInput, output: .standardOutput, log: .standardError)
let isFollower = options.linked?.follows ?? false
/// Of two linked boards, the left one shows both on the TV.
private let side = destination != nil && isFollower ? SideOutput(output: window.output, size: StreamOutput.size) : nil
private let partner = destination != nil && options.linked != nil && !isFollower ? StreamPartner() : nil
private let host: PlayerHostReporting = side?.host ?? window

/// For what the user has to know: OmniEmu shows it. The right half of a
/// linked game keeps quiet, as the left one has the same reason.
@MainActor
private func fail(showing reason: String) -> Never {
    if options.linked?.follows != true { host.report(.failed(title: options.title, reason: reason)) }
    fail(reason)
}

let app = NSApplication.shared

/// Set up before the second board is started, which fails sooner.
private let stream: StreamOutput?
do {
    stream = try isFollower ? nil : destination.map { try StreamOutput(to: $0, partner: partner, uptime: uptime) { follower } }
} catch {
    fail(showing: error.localizedDescription)
}

/// Started first, so that both boards start up at the same time.
var follower: PlayerFollowing?
if options.linked != nil, !isFollower, let executable = Bundle.main.executableURL {
    do {
        guard let port = PortFinderImpl().freePort() else { throw POSIXError(.EADDRNOTAVAIL) }
        options.connect(through: port)
        follower = try FollowingPlayerImpl(
            executable: executable,
            arguments: CommandLine.arguments.dropFirst() + LinkedPlay.followerArguments(port: port),
            onOutput: partner.map { partner in { partner.read($0) } }
        )
        partner?.onCoins = { follower?.onReport?(.coins($0)) }
    } catch {
        fail(showing: "cannot start the second board: \(error.localizedDescription)")
    }
}

private let cabinetImages = CabinetImageLoaderImpl(bundle: .main)
private let cabinet = options.cabinet.flatMap { framing in
    cabinetImages.image(named: framing.art.name).map {
        CabinetPicture(
            framing: framing, image: $0, slot: framing.art.slotPicture.flatMap(cabinetImages.image),
            parts: Dictionary(uniqueKeysWithValues: framing.partPictures.compactMap { name in
                cabinetImages.image(named: name).map { (name, $0) }
            })
        )
    }
}

// OmniEmu is the app in front, and pads must work all the same.
GCController.shouldMonitorBackgroundEvents = true

/// At once, as every frame counts: the player only takes note of what it hears.
@MainActor
private func hidAccess(to matches: [HIDDeviceMatch], opensAll: Bool) -> HIDDeviceAccessing {
    HIDDeviceAccessImpl(matching: matches, on: CFRunLoopGetMain(), opensAll: opensAll, delivery: .immediately)
}

private let leaderClock = LeaderClockImpl()
let player: GamePlayer
do {
    let settings = PlayerSettingsImpl(
        console: options.console, game: options.game.lastPathComponent, discSet: options.discSet,
        inCabinet: options.cabinet != nil, onTV: destination != nil, defaults: .standard
    )
    if let speed = options.speedControl?.coreOptions(for: settings.speed) { options.coreOptions.merge(speed) { $1 } }
    let screens = options.screenControl?.choice(kept: settings.screens, onTV: destination != nil)
    if let screens, let told = options.screenControl?.coreOptions(for: screens.screens) { options.coreOptions.merge(told) { $1 } }
    // Each reader knows how its devices are reached, and nothing behind it does.
    let tvInput: (StreamedGunSource & StreamedPadSource)? = stream?.input ?? side?.input
    let tvPads = tvInput.flatMap { input in
        (stream?.shaker ?? side?.shaker).map { StreamGamepads(source: input, shaker: $0) }
    }
    let macPads = GatedGamepads(JoinedGamepads([
        GamepadInput(),
        GameCubeAdapterInput(access: hidAccess(to: GameCubeAdapter.matches, opensAll: false), log: { NSLog("%@", $0) }),
        WheelInput(access: hidAccess(to: WheelInput.matches, opensAll: false), log: { NSLog("%@", $0) }),
    ]))
    let devices = DeviceInput(
        gamepads: JoinedGamepads([macPads] + (tvPads.map { [$0] } ?? [])),
        layouts: options.inputLayouts, playerCount: options.playerCount,
        takesMouse: !options.usesGuns, keyboard: options.keyboard, settings: settings,
        hardware: DeviceWatcherImpl(
            monitor: HIDDeviceMonitorImpl(matching: ComputerKeyboard.Candidate.matches, on: CFRunLoopGetMain()),
            ignoring: PhysicalGunIdentity.isGun
        ), mice: options.mice,
        wheelsFirst: options.cabinet?.art.hasWheel == true
    )
    if options.multitaps?.isOff == false {
        // macOS lists the pads a moment after the start.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        devices.refresh()
        options.plugMultitaps(upTo: devices.lastPlayer)
    }
    options.tune(for: settings.performance)
    let captureFinder = CaptureDeviceFinderImpl(), captureAuthorizer = CaptureAuthorizerImpl()
    let session = try LibretroSession(
        options: options, disk: disk, unpacker: GameArchiveUnpackerImpl(),
        launchFiles: options.launchFiles?.maker(disk: disk, archives: ZipDirectoryReaderImpl()),
        room: RoomSenses(
            microphone: options.capture[.microphone].map {
                MicrophoneInput(source: $0, finder: captureFinder, authorizer: captureAuthorizer, clock: uptime) {
                    try MicrophoneSessionImpl(device: $0, rate: $1, queue: $2, onSound: $3)
                }
            },
            camera: options.capture[.camera].map { source in
                let macCamera = CameraInput(source: source, finder: captureFinder, authorizer: captureAuthorizer) {
                    try CameraSessionImpl(device: $0, queue: $1, onPicture: $2)
                }
                // Whoever chose one of the Mac's wants that one.
                return source == .automatic ? stream?.camera(or: macCamera) ?? macCamera : macCamera
            }
        )
    )
    let runClock = RunClock(
        stores: options.timerFiles.mapValues { RunTimerStoreImpl(file: $0, disk: disk) },
        place: options.discSet != nil && settings.sharesTimer ? .allDiscs : .disc(options.firstDisc)
    ) {
        NSLog("OmniEmuPlayer: cannot write the timer: %@", $0.localizedDescription)
    }
    let discs = DiscChanger(drive: session.discDrive, files: options.discs, current: options.firstDisc)
    let screen: GameScreen
    /// OmniEmu's window beside the TV.
    var windowScreen: GameScreen?
    let sound: SoundPlaying
    let clock: FrameClock
    if let stream {
        let beside = try GameScreen(
            renderer: MetalRenderer { SpareLayerTargetImpl(layer: $1) }, seat: .sole, sharing: LayerSharingImpl()
        )
        windowScreen = beside
        screen = try stream.makeScreen(cabinet: cabinet, seat: options.seat, duplicate: beside)
        sound = stream.sound
        clock = stream.clock
    } else if let side {
        screen = try side.makeScreen(cabinet: cabinet, seat: options.seat)
        sound = side.sound
        clock = leaderClock
    } else {
        screen = try GameScreen(renderer: MetalRenderer(cabinet: cabinet), seat: options.seat, sharing: LayerSharingImpl())
        sound = AudioOutput(notifications: .default, pan: options.seat.pan)
        clock = isFollower ? leaderClock : DisplayClockImpl { NSScreen.screens }
    }
    let coinPrinter = CoinPanelPrintImpl(
        words: options.usesGuns ? String(localized: "SHOOT TO ADD COINS") : String(localized: "INSERT COIN")
    )
    if let cabinet {
        screen.show(CabinetPrints(
            marquee: MarqueePrintImpl().image(text: options.marqueeText),
            heading: cabinet.framing.art.coinPanel.flatMap { coinPrinter.heading(size: $0.heading.size) }
        ))
    }
    let guns = options.usesGuns ? JoinedGuns(
        (tvInput.map { [StreamGuns(source: $0, layouts: options.gunLayouts)] } ?? []) + [
            GunInput(access: hidAccess(to: GunInput.matches, opensAll: true), layouts: options.gunLayouts, log: { NSLog("%@", $0) }),
        ]
    ) : nil
    player = GamePlayer(
        session: session,
        options: options,
        settings: settings,
        states: StateKeeper(
            session: session, store: SaveStateStore(files: options.stateFiles, disk: disk), clock: runClock,
            discs: discs, resumes: options.resumes, dates: DateClockImpl()
        ),
        runClock: runClock,
        runWatch: RunWatch(
            session: session, hasStart: options.keyboard != .computer, disc: options.discActivity, chosen: settings.runHolds
        ),
        fastForward: FastForward(clock: uptime),
        discs: discs,
        screen: screen,
        windowScreen: windowScreen,
        screens: screens,
        host: host,
        audio: sound,
        devices: devices,
        padGate: macPads,
        guns: guns,
        clock: clock,
        coinPrinter: coinPrinter,
        follower: follower,
        uptime: uptime,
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

let delegate = PlayerAppDelegate(player: player, app: app, process: .processInfo, onEnd: { stream?.end() }) {
    if let stream {
        // The TV's menu over the game goes through OmniEmu. The game ends
        // with the stream, though.
        let menu = Task { await window.listen { player.receiveFromWindow($0) } }
        defer { menu.cancel() }
        return await stream.listen { player.receive($0) }
    }
    guard isFollower else { return await window.listen { player.receive($0) } }
    await LeadingPlayer(input: .standardInput).listen { message in
        if case .tvInput(let input) = message {
            side?.input.take(input)
        } else if case .run(let frames, let speed) = message {
            leaderClock.run(frames: frames, speed: speed)
        } else {
            player.follow(message)
        }
    }
}
app.setActivationPolicy(.accessory)
app.delegate = delegate
app.run()
