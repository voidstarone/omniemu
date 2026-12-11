import Foundation

/// A file's size and modification date.
struct DOSFileAttributes: Codable, Equatable, Sendable {
    let size: UInt64
    let modified: Date
}

/// Reads file attributes; the `FileSystem` abstraction has none.
protocol DOSFileAttributesReading: Sendable {
    func attributes(of url: URL) -> DOSFileAttributes?
}

struct DOSFileAttributesReaderImpl: DOSFileAttributesReading {
    func attributes(of url: URL) -> DOSFileAttributes? {
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize else { return nil }
        return DOSFileAttributes(size: UInt64(size), modified: values.contentModificationDate ?? .distantPast)
    }
}

/// Collects the evidence a DOS game's files give. Not tied to an actor:
/// reads block on disk (often network) I/O and run off the main actor at
/// scan time.
protocol DOSGameEvidenceReading: Sendable {
    /// A zip's files (from its central directory: names, sizes, CRCs) or
    /// an unpacked folder's (names and sizes; programs hashed); nil when
    /// nothing can be read.
    func evidence(for media: URL, name: String) -> DOSGameEvidence?
}

struct DOSGameEvidenceReaderImpl: DOSGameEvidenceReading {
    /// File kinds hashed in a folder for libretro's exact keys (its dat's
    /// `extensions`).
    static let hashedExtensions = DOSDatParser.fileExtensions
    /// Larger files are game data, not a program or floppy image worth
    /// hashing at every scan.
    static let maxHashedFileSize: UInt64 = 16 * 1024 * 1024
    /// Hashed only near the top, where programs live.
    static let maxHashedDepth = 2
    /// A folder walk stops here: enough for identification, bounded on a
    /// network share.
    static let maxFolderFiles = 4000
    static let maxFolderDepth = 5

    let zipReader: ZipDirectoryReading
    let attributes: DOSFileAttributesReading
    let fs: FileSystem

    init(
        zipReader: ZipDirectoryReading = ZipDirectoryReaderImpl(),
        attributes: DOSFileAttributesReading = DOSFileAttributesReaderImpl(),
        fs: FileSystem = DefaultFileSystem()
    ) {
        self.zipReader = zipReader
        self.attributes = attributes
        self.fs = fs
    }

    func evidence(for media: URL, name: String) -> DOSGameEvidence? {
        var isDirectory: ObjCBool = false
        guard fs.fileExists(atPath: media.path, isDirectory: &isDirectory) else { return nil }
        let files = isDirectory.boolValue ? folderFiles(media) : archiveFiles(media)
        return files.map { DOSGameEvidence(name: name, files: $0) }
    }

    private func archiveFiles(_ archive: URL) -> [DOSGameEvidence.File]? {
        guard let members = zipReader.members(ofArchive: archive) else { return nil }
        return members
            .filter { !Self.isHidden($0.path) }
            .map { Self.file(path: $0.path, size: $0.size, crc32: $0.crc32) }
    }

    private func folderFiles(_ folder: URL) -> [DOSGameEvidence.File] {
        var files: [DOSGameEvidence.File] = []
        var pending: [(url: URL, path: [String])] = [(folder, [])]
        while files.count < Self.maxFolderFiles, let next = pending.popLast() {
            let (directory, path) = (next.url, next.path)
            let children = (try? fs.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where child.lastPathComponent != "__MACOSX" {
                var isDirectory: ObjCBool = false
                _ = fs.fileExists(atPath: child.path, isDirectory: &isDirectory)
                let childPath = path + [child.lastPathComponent]
                if isDirectory.boolValue {
                    if childPath.count < Self.maxFolderDepth { pending.append((child, childPath)) }
                } else if let size = attributes.attributes(of: child)?.size {
                    files.append(Self.file(path: childPath, size: size, crc32: crc(of: child, path: childPath, size: size)))
                }
            }
        }
        return files
    }

    /// Programs and disk images near the top are hashed for libretro's
    /// exact keys; everything else is matched by name and size.
    private func crc(of url: URL, path: [String], size: UInt64) -> UInt32? {
        guard path.count - 1 <= Self.maxHashedDepth,
              size <= Self.maxHashedFileSize,
              Self.hashedExtensions.contains(((path.last ?? "") as NSString).pathExtension.lowercased()),
              let data = try? fs.readData(from: url) else { return nil }
        return CRC32.checksum(data)
    }

    private static func file(path: [String], size: UInt64, crc32: UInt32?) -> DOSGameEvidence.File {
        let name = path.last ?? ""
        let isProgram = DOSProgramPicker.programExtensions.contains((name as NSString).pathExtension.lowercased())
        return DOSGameEvidence.File(
            name: name,
            size: size,
            crc32: crc32,
            depth: path.count - 1,
            isHelper: isProgram && DOSProgramPicker.isHelper([name])
        )
    }

    /// Finder's resource forks and dot files.
    private static func isHidden(_ path: [String]) -> Bool {
        path.contains { $0 == "__MACOSX" || $0.hasPrefix(".") }
    }
}
