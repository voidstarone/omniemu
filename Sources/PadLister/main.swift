import Foundation

/// Lists the joysticks an emulator would see, by asking the SDL 3 library
/// that emulator ships: each build orders and names pads in its own way.
/// Runs as a separate program because an emulator's library may be built
/// for the other processor type, and so that OmniEmu never loads it itself.
///
/// Usage: pad-lister <libSDL3.dylib> prints a JSON array, in SDL's order.
/// With `--watch` first it prints what the joysticks that are not gamepads,
/// and Wii Remotes, do instead, a JSON array per line each time it changes, until it is
/// stopped, its output closes or the program that started it ends.
struct ListedPad: Encodable {
    let guid: String
    let name: String
    let serial: String?
    let type: Int
    let playerIndex: Int
    let isGamepad: Bool
    let joystick: Shape?

    struct Shape: Encodable {
        let axisCount: Int
        let buttonCount: Int
        let hatCount: Int
        let mapping: String?
    }
}

/// What one joystick is doing. Matches `JoystickReading` in OmniEmu.
struct WatchedJoystick: Encodable, Equatable {
    struct Axis: Encodable, Equatable {
        /// Where the axis was when it first reported.
        let rest: Int
        let value: Int
    }

    let vendorID: Int
    let productID: Int
    /// Null until the device has reported the axis.
    let axes: [Axis?]
    let buttons: [Bool]
    /// `SDL_HAT_` bits.
    let hats: [Int]
}

/// Stands for `SDL_GUID`: a C struct of the same 16 bytes, so it is
/// returned the same way.
typealias GUID = CFUUIDBytes

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

var arguments = Array(CommandLine.arguments.dropFirst())
let watches = arguments.first == "--watch"
if watches { arguments.removeFirst() }
guard arguments.count == 1 else { fail("usage: pad-lister [--watch] <libSDL3.dylib>") }
guard let library = dlopen(arguments[0], RTLD_NOW) else {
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
let mappingText = function("SDL_GetGamepadMappingForID", as: (@convention(c) (ID) -> UnsafeMutablePointer<CChar>?).self)
let free = function("SDL_free", as: (@convention(c) (UnsafeMutableRawPointer?) -> Void).self)
typealias Count = @convention(c) (Handle) -> Int32
let axisCount = function("SDL_GetNumJoystickAxes", as: Count.self)
let buttonCount = function("SDL_GetNumJoystickButtons", as: Count.self)
let hatCount = function("SDL_GetNumJoystickHats", as: Count.self)
let quit = function("SDL_Quit", as: (@convention(c) () -> Void).self)

let joystickSubsystem: UInt32 = 0x200
let gamepadSubsystem: UInt32 = 0x2000
guard initialize(joystickSubsystem | gamepadSubsystem) else { fail("SDL_Init failed") }

// Pads SDL gets from Apple's Game Controller framework turn up shortly
// after start, once events have been handled.
let settleTime: TimeInterval = 0.3
let pumpEvents = function("SDL_PumpEvents", as: (@convention(c) () -> Void).self)

@MainActor
func pump(for time: TimeInterval) {
    let deadline = Date().addingTimeInterval(time)
    repeat {
        pumpEvents()
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
    } while Date() < deadline
}

@MainActor
func connectedIDs() -> [ID] {
    var count: Int32 = 0
    guard let list = joysticks(&count) else { return [] }
    defer { free(list) }
    return Array(UnsafeBufferPointer(start: list, count: Int(count)))
}

@MainActor
func mapping(of id: ID) -> String? {
    guard let text = mappingText(id) else { return nil }
    defer { free(text) }
    return String(cString: text)
}

@MainActor
func watchJoysticks() -> Never {
    let vendor = function("SDL_GetJoystickVendorForID", as: (@convention(c) (ID) -> UInt16).self)
    let product = function("SDL_GetJoystickProductForID", as: (@convention(c) (ID) -> UInt16).self)
    let axis = function("SDL_GetJoystickAxis", as: (@convention(c) (Handle, Int32) -> Int16).self)
    let axisRest = function(
        "SDL_GetJoystickAxisInitialState", as: (@convention(c) (Handle, Int32, UnsafeMutablePointer<Int16>) -> Bool).self
    )
    let button = function("SDL_GetJoystickButton", as: (@convention(c) (Handle, Int32) -> Bool).self)
    let hat = function("SDL_GetJoystickHat", as: (@convention(c) (Handle, Int32) -> UInt8).self)

    func reading(_ id: ID, _ handle: Handle) -> WatchedJoystick {
        WatchedJoystick(
            vendorID: Int(vendor(id)),
            productID: Int(product(id)),
            axes: (0..<max(axisCount(handle), 0)).map { number in
                var rest: Int16 = 0
                guard axisRest(handle, number, &rest) else { return nil }
                return WatchedJoystick.Axis(rest: Int(rest), value: Int(axis(handle, number)))
            },
            buttons: (0..<max(buttonCount(handle), 0)).map { button(handle, $0) },
            hats: (0..<max(hatCount(handle), 0)).map { Int(hat(handle, $0)) }
        )
    }

    /// SDL makes these gamepads, but nothing else in OmniEmu can read them.
    func isWiiRemote(_ id: ID) -> Bool { vendor(id) == 0x057e && [0x0306, 0x0330].contains(product(id)) }

    signal(SIGPIPE, SIG_DFL)
    let parent = getppid()
    var opened: [ID: Handle] = [:]
    var last: [WatchedJoystick]?
    while getppid() == parent {
        pump(for: 0.01)
        let present = connectedIDs().filter { !isGamepad($0) || isWiiRemote($0) }
        for (id, handle) in opened where !present.contains(id) {
            close(handle)
            opened[id] = nil
        }
        for id in present where opened[id] == nil { opened[id] = open(id) }
        let readings = present.compactMap { id in opened[id].map { reading(id, $0) } }
        guard readings != last, let line = try? JSONEncoder().encode(readings) else { continue }
        last = readings
        FileHandle.standardOutput.write(line + Data("\n".utf8))
    }
    quit()
    exit(0)
}

pump(for: settleTime)
if watches { watchJoysticks() }

let pads = connectedIDs().map { id -> ListedPad in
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
        isGamepad: recognized,
        joystick: handle.map {
            ListedPad.Shape(
                axisCount: Int(axisCount($0)), buttonCount: Int(buttonCount($0)), hatCount: Int(hatCount($0)),
                mapping: mapping(of: id)
            )
        }
    )
}
quit()
guard let output = try? JSONEncoder().encode(pads) else { fail("cannot encode the list") }
FileHandle.standardOutput.write(output)
