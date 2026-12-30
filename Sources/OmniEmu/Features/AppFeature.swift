import Foundation

/// A part of OmniEmu that can be turned on or off as a whole, in the config
/// file. Nothing in the app shows the choice.
struct AppFeature: Identifiable, Equatable, Sendable {
    /// Stored in the config, so it never changes.
    let id: String
    let isOnByDefault: Bool
}

extension AppFeature {
    /// The full-screen game browser inside a drawn arcade cabinet. Without
    /// it, full screen is what it is in any other app.
    static let cabinetMode = AppFeature(id: "cabinetMode", isOnByDefault: false)
    /// Real light guns: their driver, buttons, calibration and recoil.
    /// Light gun games are there without it, for a mouse.
    /// On in a build with the gun driver: `Scripts/make-app.sh --guns`.
    #if OMNIEMU_LIGHT_GUNS
    static let lightGuns = AppFeature(id: "lightGuns", isOnByDefault: true)
    #else
    static let lightGuns = AppFeature(id: "lightGuns", isOnByDefault: false)
    #endif
    /// The white border Sinden guns look for. It takes `lightGuns` too, and is
    /// off even in a build with the gun driver, which is for other guns.
    static let sinden = AppFeature(id: "sinden", isOnByDefault: false)
}
