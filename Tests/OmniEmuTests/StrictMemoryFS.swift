import Foundation
@testable import OmniEmu

/// In-memory FileSystem that behaves like the real one where it matters for
/// regression tests: reading a missing file throws, and (optionally) a
/// write fails unless its parent directory was created first.
final class StrictMemoryFS: FileSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    private var directories: Set<String> = []
    private let requiresParentDirectories: Bool

    init(requiresParentDirectories: Bool = false) {
        self.requiresParentDirectories = requiresParentDirectories
    }

    /// Seeds a file directly, bypassing the parent-directory rule.
    func seed(_ path: String, _ data: Data) {
        lock.withLock { files[path] = data }
    }

    func seed(_ path: String, text: String) {
        seed(path, Data(text.utf8))
    }

    func data(atPath path: String) -> Data? {
        lock.withLock { files[path] }
    }

    // MARK: - FileSystem

    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        lock.withLock {
            if files[path] != nil {
                isDirectory?.pointee = false
                return true
            }
            if directories.contains(path) {
                isDirectory?.pointee = true
                return true
            }
            return false
        }
    }

    func isExecutableFile(atPath path: String) -> Bool { false }

    /// Files directly inside `url`, sorted by path.
    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        let parent = url.path
        return lock.withLock {
            files.keys
                .filter { ($0 as NSString).deletingLastPathComponent == parent }
                .sorted()
                .map { URL(fileURLWithPath: $0, isDirectory: false) }
        }
    }

    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        lock.withLock {
            var path = url.path
            directories.insert(path)
            guard createIntermediates else { return }
            while path != "/" && !path.isEmpty {
                path = (path as NSString).deletingLastPathComponent
                directories.insert(path)
            }
        }
    }

    func removeItem(at url: URL) throws {
        let removed = lock.withLock { files.removeValue(forKey: url.path) != nil }
        guard removed else { throw CocoaError(.fileNoSuchFile) }
    }

    func readData(from url: URL) throws -> Data {
        guard let data = lock.withLock({ files[url.path] }) else { throw CocoaError(.fileReadNoSuchFile) }
        return data
    }

    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
        let parent = url.deletingLastPathComponent().path
        let written = lock.withLock { () -> Bool in
            if requiresParentDirectories, !directories.contains(parent) {
                return false
            }
            files[url.path] = data
            return true
        }
        guard written else { throw CocoaError(.fileNoSuchFile) }
    }
}
