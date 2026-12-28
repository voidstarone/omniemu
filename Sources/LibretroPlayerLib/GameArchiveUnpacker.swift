import Foundation

/// Takes a game out of its zip.
public protocol GameArchiveUnpacking: Sendable {
    /// Puts every file with one of `extensions` directly into `folder`.
    /// False when the archive is damaged; none matching is no damage.
    func unpack(_ archive: URL, extensions: Set<String>, into folder: URL) throws -> Bool
}

/// Runs the system's `unzip`.
public struct GameArchiveUnpackerImpl: GameArchiveUnpacking {
    public init() {}

    public func unpack(_ archive: URL, extensions: Set<String>, into folder: URL) throws -> Bool {
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        // -j drops the archive's folders, so nothing lands outside `folder`.
        unzip.arguments = ["-o", "-q", "-j", "-C", archive.path]
            + extensions.sorted().map { "*.\($0)" }
            + ["-d", folder.path]
        unzip.standardInput = FileHandle.nullDevice
        unzip.standardOutput = FileHandle.nullDevice
        unzip.standardError = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        // unzip complains about every extension the archive lacks, which is
        // normal; 0, 1 (warnings) and 11 (no match) leave whole files.
        return [0, 1, 11].contains(unzip.terminationStatus)
    }
}
