import Foundation
@testable import OmniEmu

extension GameDefinition {
    /// Test factory: every parameter is defaulted, so a test states only
    /// the fields it cares about. Title defaults to the short name, the
    /// system key to "<emulatorID>:arcade" and the media path to
    /// "/roms/<shortName>.zip".
    static func fixture(
        shortName: String = "game",
        title: String? = nil,
        year: String? = nil,
        publisher: String? = nil,
        emulatorID: String = "mame",
        systemKey: String? = nil,
        systemTitle: String = "Arcade",
        mediaPath: String? = nil,
        serial: String? = nil,
        launchName: String? = nil,
        consoleKey: String? = nil,
        consoleTitle: String? = nil,
        launchHints: [String: String] = [:],
        isLightGun: Bool = false,
        isBios: Bool = false,
        cloneOf: String? = nil,
        cloneOfTitle: String? = nil,
        genre: String? = nil,
        controls: [String] = [],
        buttons: Int = 0,
        isFavorite: Bool = false,
        available: Bool = true
    ) -> GameDefinition {
        GameDefinition(
            shortName: shortName,
            title: title ?? shortName,
            year: year,
            publisher: publisher,
            systemKey: systemKey ?? "\(emulatorID):arcade",
            systemTitle: systemTitle,
            emulatorID: emulatorID,
            mediaURL: URL(fileURLWithPath: mediaPath ?? "/roms/\(shortName).zip", isDirectory: false),
            serial: serial,
            launchName: launchName,
            consoleKey: consoleKey,
            consoleTitle: consoleTitle,
            launchHints: launchHints,
            isLightGun: isLightGun,
            isBios: isBios,
            cloneOf: cloneOf,
            cloneOfTitle: cloneOfTitle,
            genre: genre,
            controls: controls,
            buttons: buttons,
            isFavorite: isFavorite,
            available: available
        )
    }
}

extension GameDefinition {
    static let linkedCabinetFixture = fixture(
        shortName: "arcade/timecrs2", title: "Time Crisis II", emulatorID: BackendID.libretro, mediaPath: "/share/roms/timecrs2.zip",
        launchName: "timecrs2", consoleKey: "arcade", isLightGun: true
    )
}
