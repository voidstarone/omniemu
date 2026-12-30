import CryptoKit
import FileAccess
import Foundation

/// A file on the web that must be exactly the one OmniEmu was tested with.
struct PinnedDownload: Hashable, Sendable {
    let url: URL
    /// Lowercase hexadecimal.
    let sha256: String
    let size: Int64

    func matches(_ data: Data) -> Bool {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }

    /// For the user, when the file is another one.
    var mismatchText: String {
        String(localized: "The download from \(url.host ?? "") is not the expected file, so it was not used.")
    }
}

/// Lets a download through only when it is the pinned file.
struct PinnedDownloaderImpl: FileDownloading {
    let pinned: PinnedDownload
    let downloader: FileDownloading
    let files: FileReading & FileWriting

    func download(_ url: URL, to destination: URL) async -> HTTPResponse {
        let response = await downloader.download(url, to: destination)
        guard case .ok = response else { return response }
        do {
            if pinned.matches(try files.readData(from: destination)) { return response }
        } catch {
            return .failed(error.localizedDescription)
        }
        try? files.removeItem(at: destination)
        return .failed(pinned.mismatchText)
    }
}

/// A published build of MAME for the Mac, and the SDL it needs.
///
/// The MAME project itself publishes no Mac builds. Apple silicon gets ours,
/// which tells light guns apart (https://github.com/voidstarone/mame); Intel
/// gets the one MAME's site points Mac users to. They are not notarized, so
/// the checksums are what vouches for them. A newer MAME is a new value here.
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
    /// What this build cannot do, for the user; nil when nothing is missing.
    var limitation: String?

    static let appleSilicon = MAMERelease(
        version: "0.289",
        archive: PinnedDownload(
            url: URL(string: "https://github.com/voidstarone/mame/releases/download/mame0289-omniemu1/mame0289-omniemu1-macos-arm64.zip")!,
            sha256: "4f4c8cf2b06d7e708b8bd5ff03dc7402fb505d38cf0ff803794a78532dbb84b6",
            size: 114_913_146
        ),
        folder: "mame0289-omniemu1-macos-arm64",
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
        sdlFramework: "SDL3.xcframework/macos-arm64_x86_64/SDL3.framework",
        limitation: String(localized: "This is the standard MAME: it cannot tell light guns apart. For those, choose a MAME with the iohid gun input under Executable.")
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

/// Where OmniEmu keeps its own MAME: always in the user's Application
/// Support, wherever OmniEmu's data folders are.
enum OwnMAMEFolder {
    /// Below Application Support.
    static let path = "OmniEmu/MAME"
    static let executableName = "mame"
}
