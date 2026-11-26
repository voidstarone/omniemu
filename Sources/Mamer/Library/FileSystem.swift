import Foundation

/// Filesystem access behind a protocol so components can be tested with an
/// in-memory fake instead of the FileManager.default singleton.
protocol FileSystem: Sendable {
    var temporaryDirectory: URL { get }
    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool
    func isExecutableFile(atPath path: String) -> Bool
    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL]
    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws
    func removeItem(at url: URL) throws
    func readData(from url: URL) throws -> Data
    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws
    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws
    /// Root paths of currently mounted volumes, used to mark games on
    /// disconnected volumes as unavailable. A requirement (not a protocol
    /// extension) so fakes report their own mounts, never the real
    /// machine's.
    func mountedVolumeRoots() -> Set<String>
}

extension FileSystem {
    func fileExists(atPath path: String) -> Bool {
        fileExists(atPath: path, isDirectory: nil)
    }

    /// Fake-friendly defaults: tests that never touch symlinks or mounts
    /// get harmless behavior instead of having to hand-implement the
    /// production details. DefaultFileSystem overrides all three.
    var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory
    }

    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: destinationURL)
    }

    /// Fakes report no mounts, so availability logic never thinks a fake
    /// game lives on a real (or missing) volume.
    func mountedVolumeRoots() -> Set<String> {
        []
    }
}

/// Production implementation backed by the real filesystem.
struct DefaultFileSystem: FileSystem {
    var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory
    }

    func mountedVolumeRoots() -> Set<String> {
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil,
            options: [.skipHiddenVolumes]
        ) ?? []
        return Set(urls.map(\.path))
    }

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        FileManager.default.fileExists(atPath: path, isDirectory: isDirectory)
    }

    func isExecutableFile(atPath path: String) -> Bool {
        FileManager.default.isExecutableFile(atPath: path)
    }

    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: options)
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: createIntermediates)
    }

    func removeItem(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    func readData(from url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
        try data.write(to: url, options: options)
    }

    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: destinationURL)
    }
}
