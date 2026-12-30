import LibretroPlayerLib

/// The light guns plugged into the TV. Their aim is as the guns calibrated
/// it themselves.
@MainActor
final class StreamGunsImpl: GunReading {
    private let source: StreamedGunSource
    /// What the guns' buttons do, by slot.
    private var layouts: [Int: GunButtonLayout]

    init(source: StreamedGunSource, layouts: [Int: GunButtonLayout]) {
        self.source = source
        self.layouts = layouts
    }

    func use(_ layouts: [Int: GunButtonLayout]) { self.layouts = layouts }

    func states() -> [GunState] {
        source.takeGuns().sorted { $0.key < $1.key }.compactMap { slot, gun in
            GunState(stickReport: gun.report, layout: layouts[slot] ?? .standard)
        }
    }
}
