import FileAccess
import Foundation

/// In-memory disk shared by the test suite: nothing touches the real one,
/// so tests using it are fast, isolated and safe to run in parallel.
///
/// Paths are plain strings; nothing is created implicitly except by the
/// FileSystem calls themselves (`writeData`, `createDirectory`,
/// `createSymbolicLink`) and the `add…`/`write` seeding helpers.
///
/// A lenient one writes into folders nobody made, lists missing folders as
/// empty and removes missing items; a strict one refuses, as the real disk
/// does.
final class FakeFS: HostFileSystem, @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private let strict: Bool
    private var files: Set<String> = []
    private var dirs: Set<String> = []
    private var data: [String: Data] = [:]
    private var symlinks: [String: URL] = [:]
    private var modified: [String: Date] = [:]
    var executablePaths: Set<String> = []
    /// Fixed fake location, so code deriving paths from the temp directory
    /// never points at the real machine's.
    var temporaryDirectory = URL(fileURLWithPath: "/fake-fs/tmp", isDirectory: true)
    var homeDirectory = URL(fileURLWithPath: "/fake-fs/home", isDirectory: true)
    var applicationSupportDirectory = URL(fileURLWithPath: "/fake-fs/home/Library/Application Support", isDirectory: true)
    var cachesDirectory = URL(fileURLWithPath: "/fake-fs/home/Library/Caches", isDirectory: true)
    /// Volume roots reported as mounted; empty by default.
    var volumes: [MountedVolume] = []
    var networkRoots: Set<String> = []
    /// Folders on drives without a Trash.
    var trashlessFolders: [String] = []
    private(set) var trashed: [String] = []
    /// When what is written from now on was changed.
    var now = Date(timeIntervalSinceReferenceDate: 0)

    init(strict: Bool = false) {
        self.strict = strict
        if strict { dirs = ["/", "/fake-fs", "/fake-fs/tmp"] }
    }

    // MARK: - Seeding and inspection helpers

    func addFile(_ path: String) { lock.withLock { _ = files.insert(path) } }
    func addDir(_ path: String) { lock.withLock { _ = dirs.insert(path) } }

    /// Seeds a UTF-8 text file.
    func write(_ path: String, _ contents: String) {
        lock.withLock { store(Data(contents.utf8), at: path) }
    }

    /// UTF-8 contents of a file, or nil when it does not exist.
    func string(atPath path: String) -> String? {
        guard let stored = try? readData(from: URL(fileURLWithPath: path, isDirectory: false)) else { return nil }
        return String(data: stored, encoding: .utf8)
    }

    /// Target of a symlink made with `createSymbolicLink`, or nil.
    func destinationOfSymbolicLink(atPath path: String) -> URL? {
        lock.withLock { symlinks[path] }
    }

    /// Every file and folder below `directory`, relative to it, sorted.
    func paths(below directory: URL) -> [String] {
        let prefix = directory.path + "/"
        return lock.withLock { files.union(dirs) }
            .filter { $0.hasPrefix(prefix) }
            .map { String($0.dropFirst(prefix.count)) }
            .sorted()
    }

    private func store(_ contents: Data, at path: String) {
        data[path] = contents
        files.insert(path)
        modified[path] = now
    }

    private func holds(_ path: String) -> Bool { files.contains(path) || dirs.contains(path) }

    private func requireParent(of path: String) throws {
        guard strict, !dirs.contains((path as NSString).deletingLastPathComponent) else { return }
        throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
    }

    // MARK: - FileSystem

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        lock.withLock {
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
    }

    func isExecutableFile(atPath path: String) -> Bool {
        lock.withLock { executablePaths.contains(path) || files.contains(path) }
    }

    /// Immediate children (files and directories) of `url`, sorted by path.
    /// A directory that only exists as the parent of a deeper entry is
    /// listed too.
    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        try lock.withLock {
            if strict, !dirs.contains(url.path) {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
            }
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
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        lock.withLock {
            var path = url.path
            dirs.insert(path)
            while strict, createIntermediates, path != "/", !path.isEmpty {
                path = (path as NSString).deletingLastPathComponent
                dirs.insert(path)
            }
        }
    }

    /// Removes a file, symlink or directory (with everything below it).
    func removeItem(at url: URL) throws {
        try lock.withLock {
            let path = url.path
            if strict, !holds(path) { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path]) }
            let prefix = path + "/"
            func stays(_ other: String) -> Bool { other != path && !other.hasPrefix(prefix) }
            files = files.filter(stays)
            dirs = dirs.filter(stays)
            data = data.filter { stays($0.key) }
            symlinks = symlinks.filter { stays($0.key) }
            modified = modified.filter { stays($0.key) }
        }
    }

    /// Contents of a file; a file seeded with `addFile` reads as empty.
    /// Throws the same "no such file" error as the real filesystem for a
    /// path that was never created, so missing-file handling is exercised.
    func readData(from url: URL) throws -> Data {
        try lock.withLock {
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
    }

    func writeData(_ newData: Data, to url: URL, options: Data.WritingOptions) throws {
        try lock.withLock {
            try requireParent(of: url.path)
            store(newData, at: url.path)
        }
    }

    // MARK: - FileDescribing

    func describe(_ url: URL) throws -> FileDescription {
        try lock.withLock {
            let path = url.path
            guard holds(path) else { throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: path]) }
            let isRegularFile = files.contains(path) && symlinks[path] == nil
            return FileDescription(
                url: url,
                isDirectory: dirs.contains(path) && !files.contains(path),
                isRegularFile: isRegularFile,
                size: isRegularFile ? Int64(data[path]?.count ?? 0) : 0,
                modified: modified[path] ?? now
            )
        }
    }

    func describeContents(of directory: URL) throws -> [FileDescription] {
        try contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: []).map { url in
            // Lists parents nobody made, too.
            (try? describe(url)) ?? FileDescription(url: url, isDirectory: true, isRegularFile: false, size: 0, modified: now)
        }
    }

    // MARK: - FileRelocating

    func moveItem(at source: URL, to destination: URL) throws {
        try lock.withLock {
            try copyItem(at: source, to: destination)
            try removeItem(at: source)
        }
    }

    func copyItem(at source: URL, to destination: URL) throws {
        try lock.withLock {
            let from = source.path, to = destination.path
            guard holds(from) else { throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: from]) }
            guard !holds(to) else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: to]) }
            try requireParent(of: to)
            func moved(_ path: String) -> String? {
                path == from ? to : path.hasPrefix(from + "/") ? to + path.dropFirst(from.count) : nil
            }
            files.formUnion(files.compactMap(moved))
            dirs.formUnion(dirs.compactMap(moved))
            for (path, contents) in data { if let new = moved(path) { data[new] = contents } }
            for (path, target) in symlinks { if let new = moved(path) { symlinks[new] = target } }
            for (path, date) in modified { if let new = moved(path) { modified[new] = date } }
        }
    }

    func replaceItem(at url: URL, with replacement: URL) throws {
        try lock.withLock {
            guard holds(replacement.path) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: replacement.path])
            }
            if holds(url.path) { try removeItem(at: url) }
            try moveItem(at: replacement, to: url)
        }
    }

    func renameFile(at source: URL, over destination: URL) throws {
        try replaceItem(at: destination, with: source)
    }

    // MARK: - FileTrashing

    func hasTrash(for url: URL) -> Bool { !trashlessFolders.contains { url.path.hasPrefix($0 + "/") } }

    func trashItem(at url: URL) throws {
        try lock.withLock {
            guard hasTrash(for: url) else { throw CocoaError(.featureUnsupported) }
            guard holds(url.path) else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]) }
            try removeItem(at: url)
            trashed.append(url.path)
        }
    }

    // MARK: - FileTransferring

    func copyContents(of source: URL, to destination: URL, advanced: (Int) -> Void) throws {
        let contents = try readData(from: source)
        try writeData(Data(), to: destination, options: [])
        let chunk = 4 << 20
        for start in stride(from: 0, to: contents.count, by: chunk) {
            try Task.checkCancellation()
            let end = min(start + chunk, contents.count)
            try writeData(contents.prefix(end), to: destination, options: [])
            advanced(end - start)
        }
    }

    // MARK: - FilePartReading

    func readPart(of url: URL, at offset: UInt64, count: Int) throws -> Data {
        Data(try readData(from: url).dropFirst(Int(offset)).prefix(count))
    }

    func setModificationDate(_ date: Date, of url: URL) throws {
        try lock.withLock {
            guard holds(url.path) else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]) }
            modified[url.path] = date
        }
    }

    // MARK: - SymbolicLinking

    func resolvingSymbolicLinks(in url: URL) -> URL { lock.withLock { symlinks[url.path] } ?? url }

    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        try lock.withLock {
            try requireParent(of: url.path)
            symlinks[url.path] = destinationURL
            files.insert(url.path)
        }
    }

    // MARK: - VolumeListing

    func mountedVolumeRoots() -> Set<String> { Set(volumes.map(\.rootPath)) }
    func mountedNetworkRoots() -> Set<String> { networkRoots }
    func mountedVolumes() -> [MountedVolume] { volumes }
}
