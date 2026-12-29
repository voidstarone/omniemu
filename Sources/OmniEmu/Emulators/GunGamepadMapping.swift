import Foundation

/// SDL gamecontroller mappings for the virtual gun devices, so emulators
/// without light-gun support still see the guns as ordinary gamepads
/// (RetroArch, PCSX2, RPCS3, and SDL-based frontends in general).
///
/// The mapping pins the device's raw layout — buttons 0-7, d-pad as
/// buttons 8-11, absolute aim on the left stick, spring deflection
/// (Rx/Ry) on the right stick — to the SDL_GAMECONTROLLERCONFIG format
/// every SDL build reads. Each gun's stick and pad share that layout;
/// GUIDs come from `GunSDLIdentity`, so mappings and emulator bindings
/// stay consistent when the dext changes.
enum GunGamepadMapping {
    /// One mapping line per virtual stick and pad, newline-joined for
    /// the SDL_GAMECONTROLLERCONFIG environment variable. The pads carry
    /// the Xbox 360 VID/PID, so without their own exact-GUID line SDL
    /// would apply its built-in Xbox 360 layout to them.
    nonisolated static var controllerConfig: String {
        let sticks = GunSDLIdentity.slots.map { sdlMapping(slot: $0) }
        let pads = GunSDLIdentity.slots.map { padMapping(slot: $0) }
        return (sticks + pads).joined(separator: "\n")
    }

    /// `guid,name,platform:macOS,a:b0,b:b1,...,leftx:a0,...` for one stick.
    nonisolated static func sdlMapping(slot: Int) -> String {
        mapping(guid: GunSDLIdentity.stickGuid(slot: slot), name: stickName(slot: slot))
    }

    /// Name of a slot's stick, as SDL-based emulators list it.
    nonisolated static func stickName(slot: Int) -> String {
        "OmniEmu Gun \(slot) Stick"
    }

    /// Mapping line for one slot's pad (same layout as the stick). The
    /// name is what index-binding emulators (PCSX2) list the gun as; the
    /// player number matches the gun's own player LEDs (same product-ID
    /// rule as the dext's slot assignment).
    nonisolated static func padMapping(slot: Int, platform: String = "macOS") -> String {
        mapping(guid: GunSDLIdentity.padGuid(slot: slot), name: padName(slot: slot), platform: platform)
    }

    /// Display name of a slot's pad.
    nonisolated static func padName(slot: Int) -> String {
        "RS3 Reaper P\(slot)"
    }

    private nonisolated static func mapping(guid: String, name: String, platform: String = "macOS") -> String {
        "\(guid),\(name),platform:\(platform),"
            + "a:b0,b:b1,x:b2,y:b3,back:b4,start:b5,"
            + "leftshoulder:b6,rightshoulder:b7,"
            + "dpup:b8,dpdown:b9,dpright:b10,dpleft:b11,"
            + "leftx:a0,lefty:a1,rightx:a2,righty:a3,"
    }
}
