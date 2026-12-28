import Foundation

/// How far a game's copy has come.
struct LocalCopyProgress: Equatable, Sendable {
    let copied: Int64
    let total: Int64

    var fraction: Double { total > 0 ? min(Double(copied) / Double(total), 1) : 1 }
}

/// The disk as copying games needs it.
typealias GameCopyingDisk = FileSystem & FileDescribing & FileRelocating & FileTransferring

/// One game copied to this Mac. Its folder holds the files and a record of
/// them, so that a later run can finish what a crash left undone. Blocks on
/// disk I/O.
struct LocalGameCopy: Codable, Sendable {
    let title: String
    /// Where the files came from, and what they were then.
    let source: URL
    private(set) var originals: [GameFileSet.File]
    /// The same files as they were once copied. What differs from this
    /// later was written by the emulator.
    private(set) var copies: [GameFileSet.File] = []

    private static let recordName = "copy.json"

    var size: Int64 { originals.reduce(0) { $0 + $1.size } }

    /// The folder around the game keeps its name, which RetroArch finds
    /// settings by.
    static func files(in directory: URL, source: URL) -> URL {
        directory.appendingPathComponent("files", isDirectory: true)
            .appendingPathComponent(source.lastPathComponent, isDirectory: true)
    }

    /// Copies `set` into `directory`, which must not exist yet. Leaves
    /// nothing there when it fails or is cancelled.
    static func make(
        of set: GameFileSet, title: String, in directory: URL, on disk: GameCopyingDisk, progress: (LocalCopyProgress) -> Void
    ) throws -> LocalGameCopy {
        do {
            let folder = files(in: directory, source: set.folder)
            let parents = set.files.map { ($0.path as NSString).deletingLastPathComponent }
            for path in Set([""] + set.directories + parents) {
                try disk.createDirectory(
                    at: folder.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true
                )
            }
            var copy = LocalGameCopy(title: title, source: set.folder, originals: set.files)
            var copied: Int64 = 0
            for file in set.files {
                let target = folder.appendingPathComponent(file.path)
                try disk.copyContents(of: set.folder.appendingPathComponent(file.path), to: target) {
                    copied += Int64($0)
                    progress(LocalCopyProgress(copied: copied, total: set.size))
                }
                try disk.setModificationDate(file.modified, of: target)
                let written = try GameFileSet.describe(file.path, in: folder, on: disk)
                guard written.size == file.size else { throw CocoaError(.fileReadCorruptFile) }
                copy.copies.append(written)
            }
            try copy.record(in: directory, on: disk)
            return copy
        } catch {
            try? disk.removeItem(at: directory)
            throw error
        }
    }

    private func record(in directory: URL, on disk: FileWriting) throws {
        try disk.writeData(
            JSONEncoder().encode(self), to: directory.appendingPathComponent(Self.recordName), options: .atomic
        )
    }

    func isCurrent(for set: GameFileSet) -> Bool { Set(originals) == Set(set.files) }

    /// The copy an earlier run left in `directory`; nil when it was never
    /// finished, and so never played.
    static func left(in directory: URL, on disk: FileReading) -> LocalGameCopy? {
        (try? disk.readData(from: directory.appendingPathComponent(recordName)))
            .flatMap { try? JSONDecoder().decode(LocalGameCopy.self, from: $0) }
    }

    // MARK: - Files the emulator wrote

    /// Puts what the emulator wrote into the copy back beside the original,
    /// as if the game had been played there: saves of games that keep them
    /// in their own folder. What cannot go there, because the drive is gone
    /// or the file changed there meanwhile, goes to `recovered` instead.
    /// Returns whether anything did; throws when a file could be saved in
    /// neither place, and the copy must stay.
    mutating func saveChanges(from directory: URL, recovered: URL, on disk: GameCopyingDisk) throws -> Bool {
        let folder = Self.files(in: directory, source: source)
        let known = Dictionary(copies.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = try GameFileSet.contents(of: "", in: folder, on: disk).files.filter { known[$0.path] != $0 }
        guard !changed.isEmpty else { return false }
        var hasRecovered = false
        for file in changed {
            let written = folder.appendingPathComponent(file.path)
            do {
                try putBack(written, path: file.path, on: disk)
                // Copy and original are the same again, both newer.
                originals.removeAll { $0.path == file.path }
                originals.append(try GameFileSet.describe(file.path, in: source, on: disk))
            } catch {
                NSLog("Mamer: cannot save %@ beside the game: %@", file.path, error.localizedDescription)
                try Self.replace(recovered.appendingPathComponent(title.replacingOccurrences(of: "/", with: "-"))
                    .appendingPathComponent(file.path), with: written, on: disk)
                hasRecovered = true
            }
            copies.removeAll { $0.path == file.path }
            copies.append(file)
        }
        try record(in: directory, on: disk)
        return hasRecovered
    }

    private func putBack(_ written: URL, path: String, on disk: GameCopyingDisk) throws {
        let target = source.appendingPathComponent(path)
        guard disk.fileExists(atPath: source.path) else { throw CocoaError(.fileNoSuchFile) }
        // Someone else's newer file is never written over.
        if disk.fileExists(atPath: target.path) {
            let now = try GameFileSet.describe(path, in: source, on: disk)
            guard originals.contains(now) else { throw CocoaError(.fileWriteFileExists) }
        }
        try Self.replace(target, with: written, on: disk)
    }

    /// Whole or not at all: the old file stays until the new one is there.
    private static func replace(_ target: URL, with file: URL, on disk: GameCopyingDisk) throws {
        try disk.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let partial = target.appendingPathExtension("mamer-partial")
        try? disk.removeItem(at: partial)
        do {
            try disk.copyItem(at: file, to: partial)
            try disk.renameFile(at: partial, over: target)
        } catch {
            try? disk.removeItem(at: partial)
            throw error
        }
    }
}
