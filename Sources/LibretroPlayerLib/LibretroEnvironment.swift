import CLibretro
import Foundation

/// Answers the questions and requests a core sends its frontend. Commands
/// not handled here return false, which libretro defines as "unsupported";
/// cores fall back on their own.
final class LibretroEnvironment {
    private(set) var pixelFormat = CorePixelFormat.xrgb1555
    /// Set when the core changes its picture shape or timing mid-game.
    private(set) var avInfo: retro_system_av_info?
    private(set) var shutdownRequested = false
    /// Set when the core draws with the GPU.
    private(set) var hardware: HardwareRenderer?

    /// Set when the core wants to hear of every key.
    private(set) var keyboardCallback: retro_keyboard_event_t?

    /// Set when the core lets discs be changed.
    private(set) var discDrive: retro_disk_control_callback?

    /// Nil when the core is to do without.
    let microphone: CoreMicrophone?
    let camera: CoreCamera?
    let rumble = CoreRumble()

    private let systemDirectory: CString
    private let savesDirectory: CString
    /// The core's options at their default values.
    private var options: [String: CString] = [:]
    /// Options OmniEmu sets; they win over the defaults.
    private var overrides: [String: CString]
    /// Earlier values, which the core may still point to.
    private var replaced: [CString] = []
    /// The core has not heard yet that its options changed.
    private var hasNewOptions = false

    init(systemDirectory: URL, savesDirectory: URL, coreOptions: [String: String] = [:], room: RoomSenses = RoomSenses()) {
        microphone = room.microphone.map(CoreMicrophone.init)
        camera = room.camera.map(CoreCamera.init)
        overrides = coreOptions.mapValues(CString.init)
        self.systemDirectory = CString(systemDirectory.path)
        self.savesDirectory = CString(savesDirectory.path)
    }

    /// Changes options of the running core, which asks before each frame.
    func change(options: [String: String]) {
        for (name, value) in options {
            if let old = overrides.updateValue(CString(value), forKey: name) { replaced.append(old) }
        }
        hasNewOptions = true
    }

    func setInitialAVInfo(_ info: retro_system_av_info) {
        // Some cores announce a change while loading; that one is newer.
        if avInfo == nil { avInfo = info }
    }

    func handle(command: UInt32, data: UnsafeMutableRawPointer?) -> Bool {
        switch command {
        case UInt32(RETRO_ENVIRONMENT_SHUTDOWN):
            shutdownRequested = true
            return true
        case UInt32(RETRO_ENVIRONMENT_GET_INPUT_BITMASKS), UInt32(RETRO_ENVIRONMENT_SET_HW_SHARED_CONTEXT):
            // The context is the core's alone, so it may do as it likes there.
            return true
        default:
            guard let data else { return false }
            return handle(command: command, data: data)
        }
    }

    private func handle(command: UInt32, data: UnsafeMutableRawPointer) -> Bool {
        switch command {
        case UInt32(RETRO_ENVIRONMENT_GET_CAN_DUPE):
            data.storeBytes(of: true, as: Bool.self)
        case UInt32(RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY):
            data.storeBytes(of: systemDirectory.pointer, as: UnsafePointer<CChar>?.self)
        case UInt32(RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY):
            data.storeBytes(of: savesDirectory.pointer, as: UnsafePointer<CChar>?.self)
        case UInt32(RETRO_ENVIRONMENT_GET_LOG_INTERFACE):
            omniemu_core_log_install(data.assumingMemoryBound(to: retro_log_callback.self))
        case UInt32(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT):
            guard let format = CorePixelFormat(data.load(as: retro_pixel_format.self)) else { return false }
            pixelFormat = format
        case UInt32(RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO):
            avInfo = data.load(as: retro_system_av_info.self)
            fitHardware()
        case UInt32(RETRO_ENVIRONMENT_SET_GEOMETRY):
            guard let current = avInfo?.geometry else { return false }
            var geometry = data.load(as: retro_game_geometry.self)
            // Only a new AV info may raise the largest size.
            geometry.max_width = current.max_width
            geometry.max_height = current.max_height
            avInfo?.geometry = geometry
        case UInt32(RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER):
            data.storeBytes(of: RETRO_HW_CONTEXT_OPENGL_CORE, as: retro_hw_context_type.self)
        case UInt32(RETRO_ENVIRONMENT_SET_HW_RENDER):
            return setHardware(data.assumingMemoryBound(to: retro_hw_render_callback.self))
        case UInt32(RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK):
            keyboardCallback = data.load(as: retro_keyboard_callback.self).callback
        case UInt32(RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE):
            discDrive = data.load(as: retro_disk_control_callback.self)
        case UInt32(RETRO_ENVIRONMENT_GET_MICROPHONE_INTERFACE):
            guard microphone != nil else { return false }
            data.storeBytes(of: CoreMicrophone.interface(open: openMicrophoneCallback), as: retro_microphone_interface.self)
        case UInt32(RETRO_ENVIRONMENT_GET_CAMERA_INTERFACE):
            return camera?.connect(to: data.assumingMemoryBound(to: retro_camera_callback.self)) ?? false
        case UInt32(RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE):
            rumble.connect(to: data.assumingMemoryBound(to: retro_rumble_interface.self))
        case UInt32(RETRO_ENVIRONMENT_SET_VARIABLES):
            setOptions(data.assumingMemoryBound(to: retro_variable.self))
        case UInt32(RETRO_ENVIRONMENT_GET_VARIABLE):
            let variable = data.assumingMemoryBound(to: retro_variable.self)
            let value = variable.pointee.key.flatMap { key in
                let name = String(cString: key)
                return overrides[name] ?? options[name]
            }
            variable.pointee.value = value?.pointer
            return value != nil
        case UInt32(RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE):
            data.storeBytes(of: hasNewOptions, as: Bool.self)
            hasNewOptions = false
        default:
            return false
        }
        return true
    }

    private func setHardware(_ request: UnsafeMutablePointer<retro_hw_render_callback>) -> Bool {
        guard let renderer = HardwareRenderer(request: request.pointee) else { return false }
        hardware = renderer
        request.pointee.get_current_framebuffer = framebufferCallback
        request.pointee.get_proc_address = omniemu_gl_proc_address
        return true
    }

    /// Makes room for the core's largest picture; false when the GPU cannot.
    @discardableResult
    func fitHardware() -> Bool {
        guard let hardware, let avInfo else { return true }
        return hardware.resize(for: avInfo.geometry)
    }

    /// `variables` ends with an entry without a key.
    private func setOptions(_ variables: UnsafePointer<retro_variable>) {
        var entry = variables
        while let key = entry.pointee.key {
            if let value = entry.pointee.value, let initial = Self.defaultValue(of: String(cString: value)) {
                options[String(cString: key)] = CString(initial)
            }
            entry += 1
        }
    }

    /// An option reads "Description; default|other|another".
    static func defaultValue(of definition: String) -> String? {
        guard let separator = definition.range(of: "; ") else { return nil }
        return definition[separator.upperBound...]
            .split(separator: "|", omittingEmptySubsequences: false)
            .first.map(String.init)
    }
}

/// A C string whose address stays valid while the object lives; cores keep
/// the pointers they are handed.
private final class CString {
    let pointer: UnsafePointer<CChar>

    init(_ string: String) {
        guard let copy = strdup(string) else { fatalError("out of memory") }
        pointer = UnsafePointer(copy)
    }

    deinit { free(UnsafeMutableRawPointer(mutating: pointer)) }
}
