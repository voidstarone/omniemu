import Foundation

/// Prepares an emulator's own configuration so the light guns work in it.
/// Each backend keeps its settings somewhere different (DuckStation: one
/// file per game; PCSX2: sections of its global ini plus a controller
/// database), so the shared seam is the moment they must be current:
/// right before the emulator process spawns.
///
/// Anything beyond that moment stays with the concrete type. PCSX2's
/// writers, for example, are also installed when the provider is created,
/// so PCSX2 started by hand finds the guns too.
protocol EmulatorGunConfigurator {
    /// Brings the emulator's gun configuration up to date for one launch.
    /// `lightGuns` is whether this launch uses the guns; configurators
    /// whose settings are global (not per game) ignore both arguments.
    func prepareForLaunch(of game: GameDefinition, lightGuns: Bool)
}
