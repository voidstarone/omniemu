import CLibretro
import FileAccess
import Foundation
import IOSurface

/// One game running in one core. Use it from a single thread; the core's own
/// threads only reach `CoreExchange`.
///
/// libretro callbacks carry no context pointer, so they find the session
/// through a global: only one can be open at a time.
public final class LibretroSession {
    nonisolated(unsafe) fileprivate static var active: LibretroSession?

    public let coreName: String
    public private(set) var frame = VideoFrame()
    /// The latest picture of a core that draws with the GPU; `frame` stays
    /// empty then.
    public private(set) var hardwareFrame: IOSurfaceRef?
    /// Room for `withState`.
    private var glance = Data()
    /// One pad per player, read by the core on the next frame.
    public var joypads: [JoypadState] {
        get { exchange.withControllers { $0.joypads } }
        set { exchange.withControllers { $0.joypads = newValue } }
    }
    /// Their sticks and triggers.
    public var analogs: [AnalogState] {
        get { exchange.withControllers { $0.analogs } }
        set { exchange.withControllers { $0.analogs = newValue } }
    }
    /// The core reads the sticks itself, so they need not act as the d-pad.
    public var usesAnalog: Bool { exchange.withControllers { $0.usesAnalog } }
    /// The light guns, aimed relative to the picture.
    public var guns: [GunState] {
        get { exchange.withControllers { $0.guns } }
        set { exchange.withControllers { $0.guns = newValue } }
    }

    /// The keyboard and mouse, for cores that run a computer.
    public var computer: ComputerInput {
        get { exchange.withControllers { $0.computer } }
        set { exchange.withControllers { $0.computer = newValue } }
    }
    /// The console's touch screen; nil without one.
    public var touch: TouchState? {
        get { exchange.withControllers { $0.touch } }
        set { exchange.withControllers { $0.touch = newValue } }
    }
    /// The keys the core was told are down.
    private var toldKeys: Set<UInt32> = []

    /// The port of the first gun; the second one's follows it.
    private let firstGunPort: Int
    private let allowsShortSaves: Bool
    /// The guns also answer as pointers. Only on request: cores that know
    /// light guns would take the pointer for a second device.
    private let gunsArePointers: Bool

    private let core: LibretroCore
    private let environment: LibretroEnvironment
    private let saves: BatterySaveStore
    let gameFile: GameFile
    /// Passed to the core, which may read it until the game is unloaded.
    private let gameData: NSData?
    private let exchange = CoreExchange()
    private var isOpen = false

    /// - Parameter launchFiles: makes what the core opens, where that is not
    ///   the game.
    /// - Parameter room: what cores may hear and see of it.
    public init(
        options: PlayerOptions,
        disk: FileSystem & FileDescribing & TemporaryDirectoryProviding & SymbolicLinking,
        unpacker: GameArchiveUnpacking,
        launchFiles: LaunchFileMaking? = nil,
        room: RoomSenses = RoomSenses()
    ) throws {
        guard Self.active == nil else { throw LibretroError.anotherSessionRunning }
        firstGunPort = Self.firstGunPort(among: options.devices)
        allowsShortSaves = options.allowsShortSaves
        gunsArePointers = options.gunKind.readsPointer
        core = try LibretroCore(opening: options.core)
        let version = core.apiVersion()
        guard version == UInt32(RETRO_API_VERSION) else { throw LibretroError.unsupportedAPI(version) }

        var info = retro_system_info()
        core.getSystemInfo(&info)
        coreName = info.library_name.map { String(cString: $0) } ?? options.core.lastPathComponent
        do {
            gameFile = if let set = options.arcadeSet {
                try GameFile(
                    set: set, game: options.game, saves: options.savesDirectory, hidesCrosshairs: options.usesGuns, disk: disk
                )
            } else if let launchFiles {
                try GameFile(game: options.game, files: launchFiles, saves: options.savesDirectory, disk: disk)
            } else {
                try GameFile(game: options.game, extensions: Self.extensions(of: info), disk: disk, unpacker: unpacker)
            }
            gameData = info.need_fullpath ? nil : try disk.readData(from: gameFile.url) as NSData
        } catch let error as LibretroError {
            throw error
        } catch {
            throw LibretroError.cannotReadGame(error.localizedDescription)
        }
        environment = LibretroEnvironment(
            systemDirectory: options.systemDirectory,
            savesDirectory: options.savesDirectory,
            coreOptions: options.coreOptions,
            room: room
        )
        saves = BatterySaveStore(directory: options.savesDirectory, game: options.game, disk: disk)
        // Before the core starts, so an unreadable save stops the launch.
        let saved = try saves.load()

        Self.active = self
        installCallbacks()
        core.initialize()
        do {
            try load(gameFile.url, saved: saved)
        } catch LibretroError.gameRejected where options.arcadeSet != nil {
            closeCore()
            throw LibretroError.incompleteSet(options.arcadeSet?.name ?? "")
        } catch {
            closeCore()
            throw error
        }
        // Cores set their ports up while loading, so this comes after.
        for (port, device) in options.devices.sorted(by: { $0.key < $1.key }) {
            core.setControllerPortDevice(port, device)
        }
        isOpen = true
    }

    private func closeCore() {
        core.deinitialize()
        gameFile.discard()
        Self.active = nil
    }

    /// A device id holds its kind in the low byte; Nestopia counts the
    /// Zapper as a pointer.
    private static func firstGunPort(among devices: [UInt32: UInt32]) -> Int {
        let kinds = [UInt32(RETRO_DEVICE_LIGHTGUN), UInt32(RETRO_DEVICE_POINTER)]
        return devices.filter { kinds.contains($0.value & 0xFF) }.keys.min().map(Int.init) ?? 0
    }

    /// The file types the core reads, which it lists as "nes|fds".
    private static func extensions(of info: retro_system_info) -> Set<String> {
        guard let list = info.valid_extensions else { return [] }
        return Set(String(cString: list).lowercased().split(separator: "|").map(String.init))
    }

    /// Frames per second the game is meant to run at.
    public var framesPerSecond: Double { environment.avInfo?.timing.fps ?? 60 }
    public var sampleRate: Double { environment.avInfo?.timing.sample_rate ?? 0 }
    /// The core asked to end the game.
    public var wantsToQuit: Bool { environment.shutdownRequested }

    /// Width over height of the picture as shown on its original screen.
    public var aspectRatio: Double {
        if let ratio = environment.avInfo?.geometry.aspect_ratio, ratio > 0 { return Double(ratio) }
        if let hardwareFrame { return Double(IOSurfaceGetWidth(hardwareFrame)) / Double(IOSurfaceGetHeight(hardwareFrame)) }
        guard frame.height > 0 else { return 4.0 / 3.0 }
        return Double(frame.width) / Double(frame.height)
    }

    /// The core draws with the GPU.
    public var usesHardware: Bool { environment.hardware != nil }

    /// Runs one frame and returns the sound since the last one as
    /// interleaved stereo.
    public func runFrame() -> [Int16] {
        guard isOpen else { return [] }
        environment.hardware?.makeCurrent()
        tellKeys()
        environment.camera?.deliver()
        core.run()
        return exchange.takeSound()
    }

    /// Whether the core knows what the game does to its steering wheel.
    public var hasWheelForces: Bool { core.wheelForces != nil }

    /// What it did to it in the last frame; nil for a game without one.
    public var wheelForces: WheelForces? {
        var forces = [Float](repeating: 0, count: 4)
        guard isOpen, core.wheelForces?(&forces) == true else { return nil }
        return WheelForces(
            centring: Double(forces[0]), damping: Double(forces[1]), push: Double(forces[2]), jolt: Double(forces[3])
        )
    }

    /// Whether the core shakes controllers. Some find out only once they run.
    public var hasShakes: Bool { environment.rumble.isUsed }

    /// How strongly each player's controller shook since the last call, from
    /// 0 to 1. Shorter than the number of players if the last ones never did.
    public func takeShakes() -> [Double] { isOpen ? environment.rumble.take() : [] }

    /// Tells the core which keys went up or down since the last frame.
    private func tellKeys() {
        guard let tell = environment.keyboardCallback else { return }
        let held = computer.keys
        guard held != toldKeys else { return }
        let modifiers = ComputerKeys.modifiers(of: held)
        for key in toldKeys.subtracting(held).sorted() { tell(false, key, 0, modifiers) }
        // Shift and the like have the highest numbers, and must come first.
        for key in held.subtracting(toldKeys).sorted(by: >) { tell(true, key, 0, modifiers) }
        toldKeys = held
    }

    /// Writes the battery-backed memory out if the game changed it.
    public func saveBattery() throws {
        guard isOpen, let memory = saveMemory else { return }
        try saves.save(Data(memory))
    }

    /// The whole machine as it is now, for `load(state:)`.
    public func state() throws -> Data {
        environment.hardware?.makeCurrent()
        let size = isOpen ? core.serializeSize() : 0
        guard size > 0 else { throw LibretroError.statesUnsupported }
        var state = Data(count: size)
        guard state.withUnsafeMutableBytes({ core.serialize($0.baseAddress, size) }) else {
            throw LibretroError.statesUnsupported
        }
        return state
    }

    /// Looks into the machine as it is now, many times a second without
    /// claiming new memory. Nil when the core cannot save it.
    func withState<Result>(_ look: (UnsafeRawBufferPointer) -> Result) -> Result? {
        environment.hardware?.makeCurrent()
        let size = isOpen ? core.serializeSize() : 0
        guard size > 0 else { return nil }
        if glance.count != size { glance = Data(count: size) }
        return glance.withUnsafeMutableBytes {
            core.serialize($0.baseAddress, size) ? look(UnsafeRawBufferPointer($0)) : nil
        }
    }

    public func load(state: Data) throws {
        environment.hardware?.makeCurrent()
        guard isOpen, state.withUnsafeBytes({ core.unserialize($0.baseAddress, $0.count) }) else {
            throw LibretroError.stateRejected
        }
        environment.rumble.rest()
    }

    /// The latest picture as a PNG, in its shape on the screen.
    public func thumbnail(width: Int = 640) -> Data? {
        if let hardwareFrame { return PictureSnapshot.png(of: hardwareFrame, aspectRatio: aspectRatio, width: width) }
        return PictureSnapshot.png(of: frame, aspectRatio: aspectRatio, width: width)
    }

    /// Changes core options while the game runs.
    public func change(coreOptions: [String: String]) { environment.change(options: coreOptions) }

    /// Nil where the core cannot change discs.
    public var discDrive: DiscDriving? {
        guard isOpen, let drive = environment.discDrive, drive.set_eject_state != nil, drive.get_eject_state != nil,
              drive.get_image_index != nil, drive.set_image_index != nil, drive.replace_image_index != nil else { return nil }
        return CoreDiscDrive(drive: drive) { [environment] in environment.hardware?.makeCurrent() }
    }

    /// Presses the console's reset button.
    public func reset() {
        guard isOpen else { return }
        environment.hardware?.makeCurrent()
        core.reset()
        environment.rumble.rest()
    }

    /// Ends the game, saving first. The core shuts down even when saving
    /// fails.
    public func close() throws {
        guard isOpen else { return }
        defer {
            isOpen = false
            // Not told that its context goes away: cores free their
            // graphics here, and PPSSPP crashes without them mid-boot.
            environment.hardware?.makeCurrent()
            core.unloadGame()
            environment.camera?.stop()
            closeCore()
        }
        try saveBattery()
    }

    private var saveMemory: UnsafeMutableRawBufferPointer? {
        let size = core.getMemorySize(UInt32(RETRO_MEMORY_SAVE_RAM))
        guard size > 0, let start = core.getMemoryData(UInt32(RETRO_MEMORY_SAVE_RAM)) else { return nil }
        return UnsafeMutableRawBufferPointer(start: start, count: size)
    }

    private func installCallbacks() {
        // The environment comes first: cores query it from the other setters.
        core.setEnvironment(environmentCallback)
        core.setVideoRefresh(videoCallback)
        core.setAudioSample(audioCallback)
        core.setAudioSampleBatch(audioBatchCallback)
        core.setInputPoll(inputPollCallback)
        core.setInputState(inputStateCallback)
    }

    private func load(_ game: URL, saved: Data?) throws {
        let loaded = game.path.withCString { path in
            var info = retro_game_info(path: path, data: gameData?.bytes, size: gameData?.length ?? 0, meta: nil)
            return core.loadGame(&info)
        }
        guard loaded else { throw LibretroError.gameRejected(game.lastPathComponent) }
        var avInfo = retro_system_av_info()
        core.getSystemAVInfo(&avInfo)
        environment.setInitialAVInfo(avInfo)
        do {
            guard environment.fitHardware() else { throw LibretroError.noHardwareRendering }
            environment.hardware?.contextReady()
            try restoreBattery(saved)
        } catch {
            core.unloadGame()
            throw error
        }
    }

    private func restoreBattery(_ saved: Data?) throws {
        guard let memory = saveMemory else { return }
        guard let saved else {
            saves.setBaseline(Data(memory))
            return
        }
        guard saved.count == memory.count || (allowsShortSaves && saved.count < memory.count) else {
            throw LibretroError.saveSizeMismatch(
                file: saves.file.path,
                expected: memory.count,
                found: saved.count
            )
        }
        memory.copyBytes(from: saved)
    }

    // MARK: - Called by the core

    fileprivate func handleEnvironment(_ command: UInt32, _ data: UnsafeMutableRawPointer?) -> Bool {
        environment.handle(command: command, data: data)
    }

    fileprivate var microphone: CoreMicrophone? { environment.microphone }
    fileprivate var camera: CoreCamera? { environment.camera }
    fileprivate var rumble: CoreRumble { environment.rumble }

    fileprivate var framebuffer: UInt { environment.hardware?.framebuffer ?? 0 }

    fileprivate func receiveHardwareVideo(width: Int, height: Int) {
        if let surface = environment.hardware?.finishFrame(width: width, height: height) { hardwareFrame = surface }
    }

    fileprivate func receiveVideo(_ data: UnsafeRawPointer, width: Int, height: Int, pitch: Int) {
        frame.update(from: data, width: width, height: height, pitch: pitch, format: environment.pixelFormat)
    }

    fileprivate func receiveAudio(_ samples: UnsafeBufferPointer<Int16>) {
        exchange.append(samples)
    }

    fileprivate func inputState(port: UInt32, device: UInt32, index: UInt32, id: UInt32) -> Int16 {
        let port = Int(port)
        let gun = port - firstGunPort
        let gunsArePointers = gunsArePointers
        return exchange.withControllers { controllers in
            switch Int32(bitPattern: device) {
            case RETRO_DEVICE_JOYPAD:
                return controllers.joypads.indices.contains(port) ? controllers.joypads[port].value(forID: id) : 0
            case RETRO_DEVICE_ANALOG:
                if index != UInt32(RETRO_DEVICE_INDEX_ANALOG_BUTTON) { controllers.usesAnalog = true }
                return controllers.analogs.indices.contains(port) ? controllers.analogs[port].value(index: index, id: id) : 0
            case RETRO_DEVICE_LIGHTGUN:
                return controllers.guns.indices.contains(gun) ? controllers.guns[gun].value(forID: id) : 0
            case RETRO_DEVICE_POINTER where gunsArePointers && index == 0:
                return controllers.guns.indices.contains(port) ? controllers.guns[port].pointerValue(forID: id) : 0
            case RETRO_DEVICE_POINTER where port == 0 && index == 0:
                return controllers.touch?.value(forID: id) ?? 0
            case RETRO_DEVICE_KEYBOARD:
                return controllers.computer.keys.contains(id) ? 1 : 0
            case RETRO_DEVICE_MOUSE where port == 0:
                return controllers.computer.mouseValue(forID: id)
            default:
                return 0
            }
        }
    }
}

private let environmentCallback: retro_environment_t = { command, data in
    LibretroSession.active?.handleEnvironment(command, data) ?? false
}

private let videoCallback: retro_video_refresh_t = { data, width, height, pitch in
    // No data means "same picture as before".
    guard let data else { return }
    // RETRO_HW_FRAME_BUFFER_VALID: the picture is in the framebuffer.
    if Int(bitPattern: data) == -1 {
        LibretroSession.active?.receiveHardwareVideo(width: Int(width), height: Int(height))
        return
    }
    LibretroSession.active?.receiveVideo(data, width: Int(width), height: Int(height), pitch: pitch)
}

/// The framebuffer a hardware-rendered core draws in.
let framebufferCallback: retro_hw_get_current_framebuffer_t = {
    LibretroSession.active?.framebuffer ?? 0
}

/// What the core knows the microphone by.
let openMicrophoneCallback: retro_open_mic_t = { _ in LibretroSession.active?.microphone?.handle }

let startCameraCallback: retro_camera_start_t = {
    guard let camera = LibretroSession.active?.camera else { return false }
    camera.start()
    return true
}

let stopCameraCallback: retro_camera_stop_t = { LibretroSession.active?.camera?.stop() }

let setRumbleCallback: retro_set_rumble_state_t = { port, effect, strength in
    LibretroSession.active?.rumble.set(effect, to: strength, port: Int(port)) ?? false
}

private let audioCallback: retro_audio_sample_t = { left, right in
    withUnsafeTemporaryAllocation(of: Int16.self, capacity: 2) { samples in
        samples[0] = left
        samples[1] = right
        LibretroSession.active?.receiveAudio(UnsafeBufferPointer(samples))
    }
}

private let audioBatchCallback: retro_audio_sample_batch_t = { data, frames in
    LibretroSession.active?.receiveAudio(UnsafeBufferPointer(start: data, count: frames * 2))
    return frames
}

/// Pads are sampled before each frame, so there is nothing to do here.
private let inputPollCallback: retro_input_poll_t = {}

private let inputStateCallback: retro_input_state_t = { port, device, index, id in
    LibretroSession.active?.inputState(port: port, device: device, index: index, id: id) ?? 0
}
