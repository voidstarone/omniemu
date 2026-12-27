import Foundation

/// Lists the joysticks an emulator would see, by asking the SDL 3 library
/// that emulator ships: each build orders and names pads in its own way.
/// Runs as a separate program because an emulator's library may be built
/// for the other processor type, and so that Mamer never loads it itself.
///
/// Usage: pad-lister <libSDL3.dylib>; prints a JSON array, in SDL's order.
struct ListedPad: Encodable {
    let guid: String
    let name: String
    let serial: String?
    let type: Int
    let playerIndex: Int
    let isGamepad: Bool
}

/// Stands for `SDL_GUID`: a C struct of the same 16 bytes, so it is
/// returned the same way.
typealias GUID = CFUUIDBytes

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 2 else { fail("usage: pad-lister <libSDL3.dylib>") }
guard let library = dlopen(CommandLine.arguments[1], RTLD_NOW) else {
    fail(dlerror().map { String(cString: $0) } ?? "cannot load the library")
}

func function<T>(_ name: String, as type: T.Type) -> T {
    guard let symbol = dlsym(library, name) else { fail("missing \(name)") }
    return unsafeBitCast(symbol, to: type)
}

typealias ID = UInt32
typealias Handle = OpaquePointer
typealias CText = UnsafePointer<CChar>

let initialize = function("SDL_Init", as: (@convention(c) (UInt32) -> Bool).self)
let joysticks = function("SDL_GetJoysticks", as: (@convention(c) (UnsafeMutablePointer<Int32>) -> UnsafeMutablePointer<ID>?).self)
let isGamepad = function("SDL_IsGamepad", as: (@convention(c) (ID) -> Bool).self)
let joystickName = function("SDL_GetJoystickNameForID", as: (@convention(c) (ID) -> CText?).self)
let gamepadName = function("SDL_GetGamepadNameForID", as: (@convention(c) (ID) -> CText?).self)
let guid = function("SDL_GetJoystickGUIDForID", as: (@convention(c) (ID) -> GUID).self)
let playerIndex = function("SDL_GetJoystickPlayerIndexForID", as: (@convention(c) (ID) -> Int32).self)
let gamepadType = function("SDL_GetGamepadTypeForID", as: (@convention(c) (ID) -> Int32).self)
let open = function("SDL_OpenJoystick", as: (@convention(c) (ID) -> Handle?).self)
let serial = function("SDL_GetJoystickSerial", as: (@convention(c) (Handle) -> CText?).self)
let close = function("SDL_CloseJoystick", as: (@convention(c) (Handle) -> Void).self)
let quit = function("SDL_Quit", as: (@convention(c) () -> Void).self)

let joystickSubsystem: UInt32 = 0x200
let gamepadSubsystem: UInt32 = 0x2000
guard initialize(joystickSubsystem | gamepadSubsystem) else { fail("SDL_Init failed") }

// Pads SDL gets from Apple's Game Controller framework turn up shortly
// after start, once events have been handled.
let settleTime: TimeInterval = 0.3
let pumpEvents = function("SDL_PumpEvents", as: (@convention(c) () -> Void).self)
let deadline = Date().addingTimeInterval(settleTime)
while Date() < deadline {
    pumpEvents()
    RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
}

var count: Int32 = 0
let ids = joysticks(&count).map { Array(UnsafeBufferPointer(start: $0, count: Int(count))) } ?? []
let pads = ids.map { id -> ListedPad in
    let handle = open(id)
    defer { handle.map(close) }
    let recognized = isGamepad(id)
    let name = (recognized ? gamepadName(id) : joystickName(id)).map { String(cString: $0) }
    return ListedPad(
        guid: withUnsafeBytes(of: guid(id)) { $0.map { String(format: "%02x", $0) }.joined() },
        name: name ?? "",
        serial: handle.flatMap(serial).map { String(cString: $0) },
        type: Int(gamepadType(id)),
        playerIndex: Int(playerIndex(id)),
        isGamepad: recognized
    )
}
quit()
guard let output = try? JSONEncoder().encode(pads) else { fail("cannot encode the list") }
FileHandle.standardOutput.write(output)
