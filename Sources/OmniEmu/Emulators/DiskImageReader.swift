import Foundation

/// Takes files out of disk images.
protocol DiskImageReading: Sendable {
    /// Copies the file or folder at `path` in `image` to `destination`,
    /// where nothing may be yet.
    func copy(_ path: String, from image: URL, to destination: URL) throws
}

/// Attaches the image with the system's `hdiutil`, out of the user's sight.
struct DiskImageReaderImpl: DiskImageReading {
    private static let hdiutil = "/usr/bin/hdiutil"

    let runner: ProcessRunner
    let files: FileSystem & FileRelocating

    func copy(_ path: String, from image: URL, to destination: URL) throws {
        let mount = image.deletingPathExtension().appendingPathExtension("mounted")
        try files.createDirectory(at: mount, withIntermediateDirectories: true)
        try run(["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path])
        defer { detach(mount) }
        try files.copyItem(at: mount.appendingPathComponent(path), to: destination)
    }

    private func detach(_ mount: URL) {
        do {
            try run(["detach", mount.path, "-force"])
        } catch {
            NSLog("OmniEmu: cannot detach %@: %@", mount.path, error.localizedDescription)
        }
    }

    private func run(_ arguments: [String]) throws {
        let result = try runner.run(ProcessRequest(executable: Self.hdiutil, arguments: arguments, timeout: 120))
        guard result.succeeded else {
            throw EmulatorInstallError("hdiutil \(arguments[0]) exited with status \(result.terminationStatus)")
        }
    }
}
