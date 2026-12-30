import Foundation

/// The files a game consists of, as they lie beside each other: the file
/// that is opened, the tracks and discs it names, and what emulators keep
/// next to it. Blocks on disk I/O.
struct GameFileSet: Equatable, Sendable {
    struct File: Codable, Hashable, Sendable {
        /// Relative to the set's folder.
        let path: String
        let size: Int64
        let modified: Date
    }

    enum Failure: Error {
        /// A cue sheet or playlist names files outside its own folder.
        case scattered
    }

    /// The folder `files` are relative to.
    let folder: URL
    private(set) var files: [File] = []
    /// Folders to create, for games that expect empty ones too.
    private(set) var directories: [String] = []

    var size: Int64 { files.reduce(0) { $0 + $1.size } }

    /// Files by the same name that belong to a game: parts of its disc
    /// image, patches, and saves of emulators that keep them there.
    private static let companions: Set<String> = [
        "sbi", "sub", "img", "ccd", "mdf", "ips", "bps", "ups", "key", "dkey", "wbf1", "wbf2", "wbf3",
        "srm", "sav", "rtc",
    ]

    /// The type of the folder with the contents of an Xbox 360 package, which
    /// itself has none.
    private static let packageFolderType = "data"

    /// - Parameter folderNames: folders beside the game that are part of it.
    init(game: URL, folderNames: [String] = [], on disk: FileReading & FileDescribing) throws {
        folder = game.deletingLastPathComponent()
        let game = Self.file(opening: game, on: disk)
        var isDirectory: ObjCBool = false
        guard disk.fileExists(atPath: game.path, isDirectory: &isDirectory) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: game.path])
        }
        if isDirectory.boolValue {
            try addFolder(game.lastPathComponent, on: disk)
            return
        }
        try addFile(game.lastPathComponent, on: disk)
        try addReferences(of: game.lastPathComponent, on: disk)
        let stem = game.deletingPathExtension().lastPathComponent.lowercased()
        var folderNames = Set(folderNames.map { $0.lowercased() })
        if game.pathExtension.isEmpty { folderNames.insert("\(stem).\(Self.packageFolderType)") }
        for entry in try disk.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: []) {
            let name = entry.lastPathComponent
            if entry.deletingPathExtension().lastPathComponent.lowercased() == stem,
               Self.companions.contains(entry.pathExtension.lowercased()) {
                try addFile(name, on: disk)
            } else if folderNames.contains(name.lowercased()), (try? disk.describe(entry))?.isDirectory == true {
                try addFolder(name, on: disk)
            }
        }
    }

    /// RetroArch playlists name a file in an archive as "game.zip#game.nes".
    static func file(opening url: URL, on disk: FileReading) -> URL {
        guard !disk.fileExists(atPath: url.path), let mark = url.path.lastIndex(of: "#") else { return url }
        return URL(fileURLWithPath: String(url.path[..<mark]))
    }

    /// What macOS leaves on network drives. Games that list their own
    /// folder trip over it.
    static func isClutter(_ name: String) -> Bool {
        name.hasPrefix("._") || name == ".DS_Store"
    }

    private mutating func addFile(_ path: String, on disk: FileDescribing) throws {
        guard !files.contains(where: { $0.path == path }) else { return }
        files.append(try Self.describe(path, in: folder, on: disk))
    }

    static func describe(_ path: String, in folder: URL, on disk: FileDescribing) throws -> File {
        let file = try disk.describe(folder.appendingPathComponent(path))
        return File(path: path, size: file.size, modified: file.modified)
    }

    private mutating func addFolder(_ path: String, on disk: FileDescribing) throws {
        let contents = try Self.contents(of: path, in: folder, on: disk)
        directories += contents.directories
        files += contents.files
    }

    /// Everything below a folder but the clutter.
    static func contents(
        of path: String, in folder: URL, on disk: FileDescribing
    ) throws -> (files: [File], directories: [String]) {
        var files: [File] = []
        var directories = [path]
        var pending = [path]
        while let next = pending.popLast() {
            try Task.checkCancellation()
            for entry in try disk.describeContents(of: folder.appendingPathComponent(next, isDirectory: true))
            where !isClutter(entry.url.lastPathComponent) {
                let name = entry.url.lastPathComponent
                let inner = next.isEmpty ? name : "\(next)/\(name)"
                if entry.isDirectory {
                    directories.append(inner)
                    pending.append(inner)
                } else if entry.isRegularFile {
                    files.append(try describe(inner, in: folder, on: disk))
                }
            }
        }
        return (files, directories.filter { !$0.isEmpty })
    }

    /// Copies the files into `target`, which is made. `renaming` gives a
    /// file another path there. Returns the copies; stops where it fails.
    @discardableResult
    func copy(
        to target: URL, on disk: GameCopyingDisk, renaming: (String) -> String = { $0 }, progress: (LocalCopyProgress) -> Void
    ) throws -> [File] {
        let paths = files.map { renaming($0.path) }
        for path in Set([""] + directories.map(renaming) + paths.map { ($0 as NSString).deletingLastPathComponent }) {
            try disk.createDirectory(at: target.appendingPathComponent(path, isDirectory: true), withIntermediateDirectories: true)
        }
        var copied: Int64 = 0
        return try zip(files, paths).map { file, path in
            let copy = target.appendingPathComponent(path, isDirectory: false)
            try disk.copyContents(of: folder.appendingPathComponent(file.path, isDirectory: false), to: copy) {
                copied += Int64($0)
                progress(LocalCopyProgress(copied: copied, total: size))
            }
            try disk.setModificationDate(file.modified, of: copy)
            let written = try Self.describe(path, in: target, on: disk)
            guard written.size == file.size else { throw CocoaError(.fileReadCorruptFile) }
            return written
        }
    }

    /// Follows cue sheets, GDI files and playlists to what they name.
    private mutating func addReferences(of path: String, on disk: FileReading & FileDescribing) throws {
        let url = folder.appendingPathComponent(path)
        let names: [String]
        switch url.pathExtension.lowercased() {
        case "cue": names = CueSheet.referencedFiles(in: try Self.text(of: url, on: disk))
        case "gdi": names = Self.gdiTracks(in: try Self.text(of: url, on: disk))
        case "m3u", "m3u8": names = Self.playlistEntries(in: try Self.text(of: url, on: disk))
        case "mds": names = [url.deletingPathExtension().appendingPathExtension("mdf").lastPathComponent]
        default: return
        }
        let base = (path as NSString).deletingLastPathComponent
        for name in names {
            guard !name.hasPrefix("/"), !name.split(separator: "/").contains("..") else { throw Failure.scattered }
            let inner = (base as NSString).appendingPathComponent(name)
            // A name that leads nowhere is the emulator's to complain about.
            guard !files.contains(where: { $0.path == inner }),
                  disk.fileExists(atPath: folder.appendingPathComponent(inner).path) else { continue }
            try addFile(inner, on: disk)
            try addReferences(of: inner, on: disk)
        }
    }

    private static func text(of url: URL, on disk: FileReading) throws -> String {
        String(decoding: try disk.readData(from: url), as: UTF8.self)
    }

    /// `1 0 4 2352 "track 01.bin" 0`, one line per track after the count.
    static func gdiTracks(in text: String) -> [String] {
        text.components(separatedBy: .newlines).dropFirst().compactMap { line in
            let quoted = line.split(separator: "\"", omittingEmptySubsequences: false)
            if quoted.count >= 3 { return String(quoted[1]) }
            let fields = line.split(whereSeparator: \.isWhitespace)
            return fields.count >= 5 ? String(fields[4]) : nil
        }
    }

    static func playlistEntries(in text: String) -> [String] {
        text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }
}
