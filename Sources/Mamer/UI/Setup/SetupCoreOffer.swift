/// One core of the built-in player, as the setup assistant offers it.
struct SetupCoreOffer: Equatable {
    let core: LibretroCoreID
    /// Consoles the player runs without being picked for them.
    let standard: [ConsoleCatalog.Console]
    /// Consoles it runs once picked.
    let optional: [ConsoleCatalog.Console]
    let needsFirmware: Bool

    /// Nothing runs on it until the user asks, so it starts unticked.
    var isOptIn: Bool { standard.isEmpty }
    var consoles: [ConsoleCatalog.Console] { standard + optional }

    /// One offer per core, in the order the systems first name it.
    static func offers(
        standard: [LibretroSystem] = LibretroSystem.standard,
        optional: [LibretroSystem] = LibretroSystem.optional
    ) -> [SetupCoreOffer] {
        var cores: [LibretroCoreID] = []
        for system in standard + optional where !cores.contains(system.core) { cores.append(system.core) }
        return cores.map { core in
            let picked = optional.filter { $0.core == core }
            let unpicked = standard.filter { $0.core == core }
            return SetupCoreOffer(
                core: core,
                standard: unpicked.map(\.console),
                optional: picked.map(\.console),
                needsFirmware: (unpicked + picked).contains { !$0.firmware.isEmpty }
            )
        }
    }
}
