import Foundation
@testable import mamer

/// In-memory FileSystem shared by the test suite: nothing touches the disk,
/// so tests using it are fast, isolated and safe to run in parallel.
///
/// Paths are plain strings; nothing is created implicitly except by the
/// FileSystem calls themselves (`writeData`, `createDirectory`,
/// `createSymbolicLink`) and the `add…`/`write` seeding helpers.
final class FakeFS: FileSystem, @unchecked Sendable {
    private var files: Set<String> = []
    private var dirs: Set<String> = []
    private var data: [String: Data] = [:]
    private var symlinks: [String: URL] = [:]
    var executablePaths: Set<String> = []
    /// Fixed fake location, so code deriving paths from the temp directory
    /// never points at the real machine's.
    var temporaryDirectory = URL(fileURLWithPath: "/fake-fs/tmp", isDirectory: true)
    /// Volume roots reported as mounted; empty by default.
    var mountedVolumes: Set<String> = []

    // MARK: - Seeding and inspection helpers

    func addFile(_ path: String) { files.insert(path) }
    func addDir(_ path: String) { dirs.insert(path) }

    /// Seeds a UTF-8 text file.
    func write(_ path: String, _ contents: String) {
        data[path] = Data(contents.utf8)
        files.insert(path)
    }

    /// UTF-8 contents of a file, or nil when it does not exist.
    func string(atPath path: String) -> String? {
        guard let stored = try? readData(from: URL(fileURLWithPath: path, isDirectory: false)) else { return nil }
        return String(data: stored, encoding: .utf8)
    }

    /// Target of a symlink made with `createSymbolicLink`, or nil.
    func destinationOfSymbolicLink(atPath path: String) -> URL? {
        symlinks[path]
    }

    // MARK: - FileSystem

    func mountedVolumeRoots() -> Set<String> { mountedVolumes }

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        if files.contains(path) {
            isDirectory?.pointee = false
            return true
        }
        if dirs.contains(path) {
            isDirectory?.pointee = true
            return true
        }
        return false
    }

    func isExecutableFile(atPath path: String) -> Bool {
        executablePaths.contains(path) || files.contains(path)
    }

    /// Immediate children (files and directories) of `url`, sorted by path.
    /// A directory that only exists as the parent of a deeper entry is
    /// listed too. An unknown directory lists as empty.
    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        let prefix = url.path.hasSuffix("/") ? url.path : url.path + "/"
        var children: [String: Bool] = [:] // path -> is directory
        for path in files.union(dirs) where path.hasPrefix(prefix) && path != prefix {
            let remainder = path.dropFirst(prefix.count)
            guard let name = remainder.split(separator: "/").first else { continue }
            if options.contains(.skipsHiddenFiles), name.hasPrefix(".") { continue }
            let child = prefix + String(name)
            let isLeaf = child == path
            let isDirectory = isLeaf ? dirs.contains(child) && !files.contains(child) : true
            children[child] = (children[child] ?? false) || isDirectory
        }
        return children
            .sorted { $0.key < $1.key }
            .map { URL(fileURLWithPath: $0.key, isDirectory: $0.value) }
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        dirs.insert(url.path)
    }

    /// Removes a file, symlink or directory (with everything below it).
    /// Removing a missing item is a no-op.
    func removeItem(at url: URL) throws {
        let path = url.path
        let prefix = path + "/"
        files = files.filter { $0 != path && !$0.hasPrefix(prefix) }
        dirs = dirs.filter { $0 != path && !$0.hasPrefix(prefix) }
        data = data.filter { $0.key != path && !$0.key.hasPrefix(prefix) }
        symlinks = symlinks.filter { $0.key != path && !$0.key.hasPrefix(prefix) }
    }

    /// Contents of a file; a file seeded with `addFile` reads as empty.
    /// Throws the same "no such file" error as the real filesystem for a
    /// path that was never created, so missing-file handling is exercised.
    func readData(from url: URL) throws -> Data {
        let path = url.path
        if let destination = symlinks[path], destination.path != path {
            return try readData(from: destination)
        }
        if let stored = data[path] {
            return stored
        }
        if files.contains(path) {
            return Data()
        }
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path])
    }

    func writeData(_ newData: Data, to url: URL, options: Data.WritingOptions) throws {
        data[url.path] = newData
        files.insert(url.path)
    }

    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        symlinks[url.path] = destinationURL
        files.insert(url.path)
    }
}
