import Foundation

/// Who builds and hosts a core.
struct LibretroCoreSource: Hashable, Sendable {
    let name: String
    let website: String
    /// Folder of zips named after the cores in them.
    let downloads: String

    #if arch(arm64)
    private static let architecture = "arm64"
    #else
    private static let architecture = "x86_64"
    #endif

    /// The build server RetroArch's own core downloader uses.
    static let libretro = LibretroCoreSource(
        name: Libretro.name, website: Libretro.website,
        downloads: "https://buildbot.libretro.com/nightly/apple/osx/\(architecture)/latest/"
    )

    /// Our own builds, each a release beside OmniEmu's; Apple silicon only.
    #if arch(arm64)
    static let omniEmu: LibretroCoreSource? = LibretroCoreSource(
        name: "OmniEmu", website: "https://github.com/voidstarone/omniemu/releases",
        downloads: "https://github.com/voidstarone/omniemu/releases/download/"
    )
    #else
    static let omniEmu: LibretroCoreSource? = nil
    #endif

    func url(of core: LibretroCoreID) -> URL? { URL(string: "\(downloads)\(core.fileName).zip") }
}
