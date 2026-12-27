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

    private let systemDirectory: CString
    private let savesDirectory: CString
    /// The core's options at their default values.
    private var options: [String: CString] = [:]
    /// Options Mamer sets; they win over the defaults.
    private let overrides: [String: CString]

    init(systemDirectory: URL, savesDirectory: URL, coreOptions: [String: String] = [:]) {
        overrides = coreOptions.mapValues(CString.init)
        self.systemDirectory = CString(systemDirectory.path)
        self.savesDirectory = CString(savesDirectory.path)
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
        case UInt32(RETRO_ENVIRONMENT_GET_INPUT_BITMASKS):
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
            mamer_core_log_install(data.assumingMemoryBound(to: retro_log_callback.self))
        case UInt32(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT):
            guard let format = CorePixelFormat(data.load(as: retro_pixel_format.self)) else { return false }
            pixelFormat = format
        case UInt32(RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO):
            avInfo = data.load(as: retro_system_av_info.self)
        case UInt32(RETRO_ENVIRONMENT_SET_GEOMETRY):
            guard avInfo != nil else { return false }
            avInfo?.geometry = data.load(as: retro_game_geometry.self)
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
            data.storeBytes(of: false, as: Bool.self)
        default:
            return false
        }
        return true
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
