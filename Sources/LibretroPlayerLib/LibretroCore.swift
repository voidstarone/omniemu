import CLibretro
import Foundation

public enum LibretroError: LocalizedError, Equatable {
    case cannotOpenCore(String)
    case missingSymbol(String)
    case unsupportedAPI(UInt32)
    case cannotReadGame(String)
    case gameRejected(String)
    /// By the set's name.
    case incompleteSet(String)
    case damagedArchive(String)
    case noGameInArchive(String)
    case saveSizeMismatch(file: String, expected: Int, found: Int)
    case anotherSessionRunning
    case statesUnsupported
    case stateRejected
    case noHardwareRendering

    public var errorDescription: String? {
        switch self {
        case .cannotOpenCore(let reason): "cannot open the core: \(reason)"
        case .missingSymbol(let name): "not a libretro core: it lacks \(name)"
        case .unsupportedAPI(let version): "the core uses libretro API \(version), not \(RETRO_API_VERSION)"
        case .cannotReadGame(let reason): "cannot read the game: \(reason)"
        case .gameRejected(let name): "the core could not load \(name)"
        case .incompleteSet(let name):
            String(localized: "MAME cannot start “\(name)”. The game may be incomplete, or its parent set, BIOS or hard disk image is not in your arcade folders.")
        case .damagedArchive(let name): "\(name) is damaged or not a zip archive"
        case .noGameInArchive(let name): "\(name) holds no game this core can run"
        case .saveSizeMismatch(let file, let expected, let found):
            "the save \(file) has \(found) bytes but the game needs \(expected); move it away to start afresh"
        case .statesUnsupported: "this core cannot save its state"
        case .noHardwareRendering: "this Mac cannot give the core the graphics it needs"
        case .stateRejected: "the core could not load the saved state"
        case .anotherSessionRunning: "a game is already running in this process"
        }
    }
}

/// The entry points of a loaded core. Never unloaded: many cores leave
/// threads or static state behind, and the process ends with its one game.
struct LibretroCore {
    let setEnvironment: @convention(c) (retro_environment_t?) -> Void
    let setVideoRefresh: @convention(c) (retro_video_refresh_t?) -> Void
    let setAudioSample: @convention(c) (retro_audio_sample_t?) -> Void
    let setAudioSampleBatch: @convention(c) (retro_audio_sample_batch_t?) -> Void
    let setInputPoll: @convention(c) (retro_input_poll_t?) -> Void
    let setInputState: @convention(c) (retro_input_state_t?) -> Void
    let initialize: @convention(c) () -> Void
    let deinitialize: @convention(c) () -> Void
    let apiVersion: @convention(c) () -> UInt32
    let getSystemInfo: @convention(c) (UnsafeMutablePointer<retro_system_info>?) -> Void
    let getSystemAVInfo: @convention(c) (UnsafeMutablePointer<retro_system_av_info>?) -> Void
    let loadGame: @convention(c) (UnsafePointer<retro_game_info>?) -> Bool
    let unloadGame: @convention(c) () -> Void
    let run: @convention(c) () -> Void
    let getMemoryData: @convention(c) (UInt32) -> UnsafeMutableRawPointer?
    let getMemorySize: @convention(c) (UInt32) -> Int
    let setControllerPortDevice: @convention(c) (UInt32, UInt32) -> Void
    let reset: @convention(c) () -> Void
    let serializeSize: @convention(c) () -> Int
    let serialize: @convention(c) (UnsafeMutableRawPointer?, Int) -> Bool
    let unserialize: @convention(c) (UnsafeRawPointer?, Int) -> Bool
    /// Our own addition, in cores of games with a motor in their wheel: fills in
    /// the four `WheelForces` in order. False while there are none.
    let wheelForces: (@convention(c) (UnsafeMutablePointer<Float>?) -> Bool)?

    init(opening url: URL) throws {
        guard let handle = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            throw LibretroError.cannotOpenCore(String(cString: dlerror()))
        }
        func symbol<Function>(_ name: String) throws -> Function {
            guard let address = dlsym(handle, name) else { throw LibretroError.missingSymbol(name) }
            return unsafeBitCast(address, to: Function.self)
        }
        setEnvironment = try symbol("retro_set_environment")
        setVideoRefresh = try symbol("retro_set_video_refresh")
        setAudioSample = try symbol("retro_set_audio_sample")
        setAudioSampleBatch = try symbol("retro_set_audio_sample_batch")
        setInputPoll = try symbol("retro_set_input_poll")
        setInputState = try symbol("retro_set_input_state")
        initialize = try symbol("retro_init")
        deinitialize = try symbol("retro_deinit")
        apiVersion = try symbol("retro_api_version")
        getSystemInfo = try symbol("retro_get_system_info")
        getSystemAVInfo = try symbol("retro_get_system_av_info")
        loadGame = try symbol("retro_load_game")
        unloadGame = try symbol("retro_unload_game")
        run = try symbol("retro_run")
        getMemoryData = try symbol("retro_get_memory_data")
        getMemorySize = try symbol("retro_get_memory_size")
        setControllerPortDevice = try symbol("retro_set_controller_port_device")
        reset = try symbol("retro_reset")
        serializeSize = try symbol("retro_serialize_size")
        serialize = try symbol("retro_serialize")
        unserialize = try symbol("retro_unserialize")
        wheelForces = try? symbol("retro_omniemu_wheel_forces")
    }
}
