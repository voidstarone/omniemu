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

    func url(of core: LibretroCoreID) -> URL? { URL(string: "\(downloads)\(core.fileName).zip") }
}
