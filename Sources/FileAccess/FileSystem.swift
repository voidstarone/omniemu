import Foundation

/// Reads files and lists folders.
public protocol FileReading: Sendable {
    func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool
    func isExecutableFile(atPath path: String) -> Bool
    /// `.skipsHiddenFiles` leaves out names that start with a dot.
    func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL]
    func readData(from url: URL) throws -> Data
}

/// Creates, writes and deletes files and folders.
public protocol FileWriting: Sendable {
    func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws
    func removeItem(at url: URL) throws
    func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws
}

/// What most components need of the disk. The rarer operations have
/// protocols of their own (see `FileRoles.swift`), so that a component asks
/// only for what it uses and a test's fake implements no more than that.
///
/// `FileSystemImpl` is the real one. Only composition roots create it;
/// everything else is handed one.
public protocol FileSystem: FileReading, FileWriting {}

extension FileReading {
    public func fileExists(atPath path: String) -> Bool {
        fileExists(atPath: path, isDirectory: nil)
    }

    public func isDirectory(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}
