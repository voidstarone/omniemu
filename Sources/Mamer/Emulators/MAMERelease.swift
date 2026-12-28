import Foundation

/// A file on the web that must be exactly the one Mamer was tested with.
struct PinnedDownload: Equatable, Sendable {
    let url: URL
    /// Lowercase hexadecimal.
    let sha256: String
    let size: Int64
}

/// A published build of MAME for the Mac, and the SDL it needs.
///
/// The MAME project itself publishes no Mac builds; these are the ones its
/// site points Mac users to. They are neither signed nor notarized, so the
/// checksums are what vouches for them. A newer MAME is a new value here.
struct MAMERelease: Equatable, Sendable {
    let version: String
    let archive: PinnedDownload
    /// The one folder in the archive.
    let folder: String
    /// Where the build expects SDL, which only an administrator can write.
    let libraryFolder: String
    let sdl: PinnedDownload
    /// The framework's path in SDL's disk image.
    let sdlFramework: String

    static let appleSilicon = MAMERelease(
        version: "0.289",
        archive: PinnedDownload(
            url: URL(string: "https://sdlmame.lngn.net/stable/mame0289-arm64.zip")!,
            sha256: "f1918569d10e214c57249ba2f784f6cc85e566c25bf15c50b693a8f43ce7e2d8",
            size: 122_635_185
        ),
        folder: "mame0289-arm64",
        libraryFolder: "/Library/Frameworks/SDL3.xcframework/macos-arm64_x86_64/",
        sdl: sdl3,
        sdlFramework: "SDL3.xcframework/macos-arm64_x86_64/SDL3.framework"
    )

    /// The newest one published for Intel.
    static let intel = MAMERelease(
        version: "0.286",
        archive: PinnedDownload(
            url: URL(string: "https://sdlmame.lngn.net/stable/mame0286-x86.zip")!,
            sha256: "2da21818c9102de6420de227367d523ee66708f7116169ac20b60961ddcade20",
            size: 128_321_081
        ),
        folder: "mame0286-x86",
        libraryFolder: "/Library/Frameworks/SDL3.xcframework/macos-arm64_x86_64/",
        sdl: sdl3,
        sdlFramework: "SDL3.xcframework/macos-arm64_x86_64/SDL3.framework"
    )

    #if arch(arm64)
    static let current = appleSilicon
    #else
    static let current = intel
    #endif

    private static let sdl3 = PinnedDownload(
        url: URL(string: "https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22.dmg")!,
        sha256: "9f5e89a9280b25ed82fc74f647d56fc75e5aac10da3e79851db43c9725365231",
        size: 28_602_568
    )
}

/// Where Mamer keeps its own MAME: always in the user's Application
/// Support, wherever Mamer's data folders are.
enum OwnMAMEFolder {
    /// Below Application Support.
    static let path = "Mamer/MAME"
    static let executableName = "mame"
}
