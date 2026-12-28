import CryptoKit
import Foundation

/// Downloads a published MAME and SDL, checks both, and makes one folder of
/// them that runs from anywhere. Nothing outside that folder is touched and
/// no administrator is needed.
struct MAMESetup: EmulatorSetup {
    private static let frameworks = "Frameworks"

    let mame: MAMERelease
    let files: FileSystem & FileRelocating
    let downloader: FileDownloading
    let archives: ArchiveExtracting
    let diskImages: DiskImageReading
    let libraryPaths: LibraryPathRewriting
    let runner: ProcessRunner

    var release: EmulatorRelease {
        EmulatorRelease(
            name: String(localized: "MAME \(mame.version)"),
            downloadSize: mame.archive.size + mame.sdl.size,
            limitation: String(localized: "This is the standard MAME: it cannot tell light guns apart. For those, choose a MAME with the iohid gun input under Executable.")
        )
    }

    func run(into folder: URL, report: @escaping @Sendable (String) -> Void) async throws {
        // It may hold the user's roms: never replaced.
        guard !files.fileExists(atPath: folder.path) else {
            throw EmulatorInstallError(String(localized: "There is already a folder without a working MAME at \(folder.path). Move it away first."))
        }
        // Beside the folder, so that the finished copy moves in one step.
        let work = folder.deletingLastPathComponent().appendingPathComponent(".mame-incoming", isDirectory: true)
        try? files.removeItem(at: work)
        defer { try? files.removeItem(at: work) }
        try files.createDirectory(at: work, withIntermediateDirectories: true)

        let archive = work.appendingPathComponent("mame.zip")
        let image = work.appendingPathComponent("sdl.dmg")
        report(String(localized: "Downloading MAME \(mame.version)…"))
        try await download(mame.archive, to: archive)
        report(String(localized: "Downloading SDL…"))
        try await download(mame.sdl, to: image)
        try await Self.blocking {
            report(String(localized: "Checking the downloads…"))
            try check(archive, against: mame.archive)
            try check(image, against: mame.sdl)
            report(String(localized: "Unpacking MAME \(mame.version)…"))
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try archives.extract(archive, to: unpacked)
            let copy = unpacked.appendingPathComponent(mame.folder, isDirectory: true)
            report(String(localized: "Setting up MAME \(mame.version)…"))
            try addSDL(from: image, to: copy)
            try verify(copy)
            try files.moveItem(at: copy, to: folder)
        }
    }

    private func download(_ item: PinnedDownload, to file: URL) async throws {
        let host = item.url.host ?? item.url.absoluteString
        switch await downloader.download(item.url, to: file) {
        case .ok: return
        case .status(let code): throw EmulatorInstallError("HTTP \(code) from \(host)")
        case .failed(let message): throw EmulatorInstallError("\(host): \(message)")
        }
    }

    private func check(_ file: URL, against item: PinnedDownload) throws {
        let digest = SHA256.hash(data: try files.readData(from: file))
        guard digest.map({ String(format: "%02x", $0) }).joined() == item.sha256 else {
            throw EmulatorInstallError(String(localized: "The download from \(item.url.host ?? "") is not the expected file, so it was not used."))
        }
    }

    private func addSDL(from image: URL, to copy: URL) throws {
        let folder = copy.appendingPathComponent(Self.frameworks, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = (mame.sdlFramework as NSString).lastPathComponent
        try diskImages.copy(mame.sdlFramework, from: image, to: folder.appendingPathComponent(name, isDirectory: true))
        try libraryPaths.rewrite(
            mame.libraryFolder, to: "@executable_path/\(Self.frameworks)",
            in: copy.appendingPathComponent(OwnMAMEFolder.executableName)
        )
    }

    /// Only a copy that starts is worth keeping.
    private func verify(_ copy: URL) throws {
        let executable = copy.appendingPathComponent(OwnMAMEFolder.executableName).path
        let version = MAMEVersionResolver(runner: runner, timeout: 60).version(executable: executable)
        guard version == mame.version else {
            throw EmulatorInstallError(String(localized: "MAME \(mame.version) was downloaded but does not start on this Mac."))
        }
    }

    /// Keeps work that waits for programs off the concurrency pool.
    private static func blocking(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
