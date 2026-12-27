import Foundation

/// An emulator Mamer can hand pad layouts to. The writers next to the
/// emulators' gun code turn the layouts into each one's own format.
/// Supporting another emulator means adding a value here and its writer.
struct PadEmulator: Sendable {
    /// `BackendID` of the emulator.
    let id: String
    /// Consoles whose controllers it can rebind.
    let consoleKeys: Set<String>
    let playerCount: Int
    /// Changes the emulator's launch environment makes to the inherited
    /// one, where they affect which pads it sees.
    var environment: @Sendable ([String: String]) -> [String: String] = { $0 }

    static let mame = PadEmulator(id: BackendID.mame, consoleKeys: ["arcade"], playerCount: 4)
    static let duckStation = PadEmulator(id: BackendID.duckStation, consoleKeys: ["psx"], playerCount: 2)
    static let pcsx2 = PadEmulator(
        id: BackendID.pcsx2, consoleKeys: ["ps2"], playerCount: 2,
        environment: { PCSX2GunConfigWriter.launchEnvironment(base: $0) }
    )
    static let rpcs3 = PadEmulator(id: BackendID.rpcs3, consoleKeys: ["ps3"], playerCount: 4)

    static let all = [mame, duckStation, pcsx2, rpcs3]

    /// The emulator behind a game's launch, when it takes layouts for the
    /// game's console.
    static func emulator(id: String, consoleKey: String) -> PadEmulator? {
        all.first { $0.id == id && $0.consoleKeys.contains(consoleKey) }
    }
}
