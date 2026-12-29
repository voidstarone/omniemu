import FileAccess
import XCTest

/// The real disk, for the tests whose subject hands paths to something that
/// only knows real files: SQLite, child processes, C code, file handles.
/// Every other test uses `FakeFS`.
///
/// The one place in the tests that creates it.
enum RealDisk {
    static let files: HostFileSystem = FileSystemImpl()
}

extension XCTestCase {
    /// An empty folder on the real disk, deleted after the test.
    func scratchFolder() throws -> URL {
        let url = RealDisk.files.temporaryDirectory
            .appendingPathComponent("omniemu-test-\(UUID().uuidString)", isDirectory: true)
        try RealDisk.files.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? RealDisk.files.removeItem(at: url) }
        return url
    }
}

extension FileReading {
    func names(in directory: URL) throws -> [String] {
        try contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: []).map(\.lastPathComponent)
    }

    /// UTF-8 contents of a file.
    func text(of url: URL) throws -> String {
        String(decoding: try readData(from: url), as: UTF8.self)
    }
}

extension FileWriting {
    /// Writes a file and the folders it is in.
    func put(_ data: Data, at url: URL) throws {
        try createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeData(data, to: url, options: [])
    }

    func put(_ text: String, at url: URL) throws {
        try put(Data(text.utf8), at: url)
    }
}
