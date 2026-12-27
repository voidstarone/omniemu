import CLibretro
import Foundation
import IOSurface

/// One game running in one core. Use it from a single thread.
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
    /// One pad per player, read by the core on the next frame.
    public var joypads: [JoypadState] = []
    /// Their sticks and triggers.
    public var analogs: [AnalogState] = []
    /// The core reads the sticks itself, so they need not act as the d-pad.
    public private(set) var usesAnalog = false
    /// The light guns, aimed relative to the picture.
    public var guns: [GunState] = []

    /// The port of the first gun; the second one's follows it.
    private let firstGunPort: Int
    private let allowsShortSaves: Bool

    private let core: LibretroCore
    private let environment: LibretroEnvironment
    private let saves: BatterySaveStore
    let gameFile: GameFile
    /// Passed to the core, which may read it until the game is unloaded.
    private let gameData: NSData?
    private var audio: [Int16] = []
    private var isOpen = false

    public init(options: PlayerOptions) throws {
        guard Self.active == nil else { throw LibretroError.anotherSessionRunning }
        firstGunPort = Self.firstGunPort(among: options.devices)
        allowsShortSaves = options.allowsShortSaves
        core = try LibretroCore(opening: options.core)
        let version = core.apiVersion()
        guard version == UInt32(RETRO_API_VERSION) else { throw LibretroError.unsupportedAPI(version) }

        var info = retro_system_info()
        core.getSystemInfo(&info)
        coreName = info.library_name.map { String(cString: $0) } ?? options.core.lastPathComponent
        do {
            gameFile = try GameFile(game: options.game, extensions: Self.extensions(of: info))
            gameData = info.need_fullpath ? nil : try NSData(contentsOf: gameFile.url, options: [])
        } catch let error as LibretroError {
            throw error
        } catch {
            throw LibretroError.cannotReadGame(error.localizedDescription)
        }
        environment = LibretroEnvironment(
            systemDirectory: options.systemDirectory,
            savesDirectory: options.savesDirectory,
            coreOptions: options.coreOptions
        )
        saves = BatterySaveStore(directory: options.savesDirectory, game: options.game)
        // Before the core starts, so an unreadable save stops the launch.
        let saved = try saves.load()

        Self.active = self
        installCallbacks()
        core.initialize()
        do {
            try load(gameFile.url, saved: saved)
        } catch {
            core.deinitialize()
            Self.active = nil
            throw error
        }
        // Cores set their ports up while loading, so this comes after.
        for (port, device) in options.devices.sorted(by: { $0.key < $1.key }) {
            core.setControllerPortDevice(port, device)
        }
        isOpen = true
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

    /// Runs one frame and returns its sound as interleaved stereo.
    public func runFrame() -> [Int16] {
        guard isOpen else { return [] }
        audio.removeAll(keepingCapacity: true)
        environment.hardware?.makeCurrent()
        core.run()
        return audio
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

    public func load(state: Data) throws {
        environment.hardware?.makeCurrent()
        guard isOpen, state.withUnsafeBytes({ core.unserialize($0.baseAddress, $0.count) }) else {
            throw LibretroError.stateRejected
        }
    }

    /// Presses the console's reset button.
    public func reset() {
        guard isOpen else { return }
        environment.hardware?.makeCurrent()
        core.reset()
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
            core.deinitialize()
            gameFile.discard()
            Self.active = nil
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

    fileprivate var framebuffer: UInt { environment.hardware?.framebuffer ?? 0 }

    fileprivate func receiveHardwareVideo(width: Int, height: Int) {
        if let surface = environment.hardware?.finishFrame(width: width, height: height) { hardwareFrame = surface }
    }

    fileprivate func receiveVideo(_ data: UnsafeRawPointer, width: Int, height: Int, pitch: Int) {
        frame.update(from: data, width: width, height: height, pitch: pitch, format: environment.pixelFormat)
    }

    fileprivate func receiveAudio(_ samples: UnsafeBufferPointer<Int16>) {
        audio.append(contentsOf: samples)
    }

    fileprivate func inputState(port: UInt32, device: UInt32, index: UInt32, id: UInt32) -> Int16 {
        switch Int32(bitPattern: device) {
        case RETRO_DEVICE_JOYPAD:
            return joypads.indices.contains(Int(port)) ? joypads[Int(port)].value(forID: id) : 0
        case RETRO_DEVICE_ANALOG:
            if index != UInt32(RETRO_DEVICE_INDEX_ANALOG_BUTTON) { usesAnalog = true }
            return analogs.indices.contains(Int(port)) ? analogs[Int(port)].value(index: index, id: id) : 0
        case RETRO_DEVICE_LIGHTGUN:
            let gun = Int(port) - firstGunPort
            return guns.indices.contains(gun) ? guns[gun].value(forID: id) : 0
        default:
            return 0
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
