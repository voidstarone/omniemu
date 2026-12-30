/// One core of the built-in player, as the setup assistant offers it.
struct SetupCoreOffer: Equatable {
    let core: LibretroCoreID
    let consoles: [ConsoleCatalog.Console]
    let needsFirmware: Bool
    /// Fetched once there are games for it, unless the user asks for it now.
    let isOnDemand: Bool

    /// One offer per core that can be downloaded, in the order the systems
    /// first name it.
    static func offers(
        standard: [LibretroSystem] = LibretroSystem.standard,
        onDemand: [LibretroSystem] = LibretroSystem.onDemand
    ) -> [SetupCoreOffer] {
        let systems = standard + onDemand
        return LibretroSystem.cores(of: systems).filter { $0.source != nil }.map { core in
            let run = systems.filter { $0.core == core }
            return SetupCoreOffer(
                core: core,
                consoles: run.map(\.console),
                needsFirmware: run.contains { !$0.firmware.isEmpty },
                isOnDemand: !standard.contains { $0.core == core }
            )
        }
    }
}
