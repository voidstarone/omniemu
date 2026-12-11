import Foundation
import GunCalibrationLib

/// One raw gun input captured by the rebind flow: a button-page usage
/// (mouse or joystick button), a keyboard usage, or a hat direction.
struct RawGunInput: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case button
        case key
        case hat
    }

    var kind: Kind
    /// Button number for `.button`, HID keyboard usage for `.key`, hat
    /// value 0...7 (north, clockwise) for `.hat`.
    var usage: UInt32

    /// Human label shown in the Controllers tab, e.g. "Button 2",
    /// "Key U", "Hat N".
    var displayName: String {
        switch kind {
        case .button:
            return "Button \(usage)"
        case .key:
            return "Key \(ReaperKeyMap.keyName(forUsage: usage) ?? String(format: "0x%02X", usage))"
        case .hat:
            let directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
            return "Hat \(usage < directions.count ? directions[Int(usage)] : String(usage))"
        }
    }
}

/// One target option a backend offers for a gun control: the stored
/// token and the label the UI shows.
struct GunTargetOption: Equatable, Sendable {
    let token: String
    let label: String
}

/// Rebinding for one Reaper control: a captured raw input (nil = the
/// manual default) and, per emulator backend, the input the control
/// drives there. Backends that never mapped this control have no entry.
struct ReaperControlBinding: Codable, Equatable, Sendable {
    var rawInput: RawGunInput?
    /// Backend id (AppConfig emulator id, see `BackendID`) to that
    /// backend's target token.
    var targets: [String: String] = [:]

    init(rawInput: RawGunInput? = nil, targets: [String: String] = [:]) {
        self.rawInput = rawInput
        self.targets = targets
    }

    func target(forBackend id: String) -> String? {
        targets[id]
    }

    /// Stores the backend target. A missing key means "not set" (the
    /// backend's default applies); an empty string means "explicitly
    /// unbound" (no default, nothing written).
    mutating func setTarget(_ token: String?, forBackend id: String) {
        targets[id] = token ?? ""
    }
}

/// Target catalogs per backend: the inputs a gun control can drive on
/// each system Mamer launches. MAME uses port bases that
/// `MAMECtrlrConfig` turns into GUNCODE sequences; the other backends
/// store their canonical input tokens for their per-system config
/// writers (landing one backend at a time).
enum GunTargetCatalog {
    /// MAME catalog. Player-numbered ports are paired tokens: "START"
    /// becomes START1 on the P1 gun and START2 on the P2 gun, "COIN"
    /// becomes COIN1/COIN2 — a control bound to START lands on the
    /// right player's port per gun. BUTTON rows and cabinet-wide ports
    /// (SERVICE1, TILT) keep the same port for both players.
    static let mame: [GunTargetOption] = [
        GunTargetOption(token: "BUTTON1", label: "BUTTON1"),
        GunTargetOption(token: "BUTTON2", label: "BUTTON2"),
        GunTargetOption(token: "BUTTON3", label: "BUTTON3"),
        GunTargetOption(token: "START", label: "START1 / START2"),
        GunTargetOption(token: "COIN", label: "COIN1 / COIN2"),
        GunTargetOption(token: "SERVICE1", label: "SERVICE1"),
        GunTargetOption(token: "TILT", label: "TILT"),
    ]

    /// PlayStation-style pad targets shared by PCSX2, DuckStation and
    /// RPCS3 (token = the input name each backend's config file uses).
    static let playstationPad: [GunTargetOption] = [
        GunTargetOption(token: "Cross", label: "Cross"),
        GunTargetOption(token: "Circle", label: "Circle"),
        GunTargetOption(token: "Square", label: "Square"),
        GunTargetOption(token: "Triangle", label: "Triangle"),
        GunTargetOption(token: "L1", label: "L1"),
        GunTargetOption(token: "L2", label: "L2"),
        GunTargetOption(token: "R1", label: "R1"),
        GunTargetOption(token: "R2", label: "R2"),
        GunTargetOption(token: "Start", label: "Start"),
        GunTargetOption(token: "Select", label: "Select"),
        GunTargetOption(token: "L3", label: "L3"),
        GunTargetOption(token: "R3", label: "R3"),
    ]

    /// RetroArch lightgun input binds (retroarch.cfg tokens).
    static let retroarchGun: [GunTargetOption] = [
        GunTargetOption(token: "lightgun_trigger", label: "Gun Trigger"),
        GunTargetOption(token: "lightgun_aux_a", label: "Gun Aux A"),
        GunTargetOption(token: "lightgun_aux_b", label: "Gun Aux B"),
        GunTargetOption(token: "lightgun_aux_c", label: "Gun Aux C"),
        GunTargetOption(token: "lightgun_start", label: "Gun Start"),
        GunTargetOption(token: "lightgun_select", label: "Gun Select"),
        GunTargetOption(token: "lightgun_dpad_up", label: "Gun D-pad Up"),
        GunTargetOption(token: "lightgun_dpad_down", label: "Gun D-pad Down"),
        GunTargetOption(token: "lightgun_dpad_left", label: "Gun D-pad Left"),
        GunTargetOption(token: "lightgun_dpad_right", label: "Gun D-pad Right"),
    ]

    /// Catalog per backend id. A backend missing from the table has no
    /// gun targets yet.
    ///
    /// Consumers: every catalog feeds the Controllers tab pickers (and the
    /// tokens are persisted in `ReaperControlBinding.targets`), but only
    /// `mame` also has a config writer reading the stored token
    /// (`MAMECtrlrConfig`). `playstationPad` (PCSX2, DuckStation, RPCS3)
    /// and `retroarchGun` are choosable and saved, yet nothing writes them
    /// into those emulators' configs, so choosing one has no effect on a
    /// launch yet.
    private static let catalogs: [String: [GunTargetOption]] = [
        BackendID.mame: mame,
        BackendID.pcsx2: playstationPad,
        BackendID.duckStation: playstationPad,
        BackendID.rpcs3: playstationPad,
        BackendID.retroArch: retroarchGun,
    ]

    /// The targets a backend offers; empty when it has none yet.
    static func options(forBackend id: String) -> [GunTargetOption] {
        catalogs[id] ?? []
    }
}

/// Persisted RS3 Reaper rebindings, keyed by control id (the ids in
/// `RS3ReaperProfile.controls`). A missing entry means defaults.
struct ReaperBindingConfig: Codable, Equatable, Sendable {
    var controls: [String: ReaperControlBinding] = [:]

    func binding(for controlID: String) -> ReaperControlBinding? {
        controls[controlID]
    }

    /// MAME port the control suggests by default, from the profile's
    /// mamePorts (first entry, player prefix and trailing note
    /// stripped); nil when the profile suggests no button port. Ports
    /// with a player suffix collapse to their paired catalog token
    /// (START1 -> START, COIN2 -> COIN).
    static func suggestedMAMEPort(for control: GunControl) -> String? {
        guard let firstToken = control.mamePorts.first?.split(separator: " ").first.map(String.init) else {
            return nil
        }
        var base = firstToken
            .replacingOccurrences(of: "P1_", with: "")
            .replacingOccurrences(of: "P2_", with: "")
        base = base
            .replacingOccurrences(of: "START1", with: "START")
            .replacingOccurrences(of: "START2", with: "START")
            .replacingOccurrences(of: "COIN1", with: "COIN")
            .replacingOccurrences(of: "COIN2", with: "COIN")
        guard GunTargetCatalog.mame.contains(where: { $0.token == base }) else { return nil }
        return base
    }
}
