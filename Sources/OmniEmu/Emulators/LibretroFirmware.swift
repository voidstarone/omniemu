import CryptoKit
import Foundation

/// A BIOS file as its core looks for it, known by its contents because
/// collections name the same dump many ways.
struct LibretroFirmware: Equatable, Sendable {
    private enum Contents: Equatable, Sendable {
        case md5(String)
        case marker(String)
        case archive(member: String)
        case header(String)
        case folder(member: String)
        case text(String)
        case keys(hash: String, dumpSize: Int?)
    }

    /// Relative to the system folder.
    let fileName: String
    /// In bytes. Only files this large are read, which spares hashing games.
    /// Nil for what goes by its name: archives, folders, system updates.
    let size: Int?
    /// The region whose games it runs; nil for every region.
    let region: String?
    /// The same for telling whether it fits a game; empty for every region.
    let regions: Set<GameRegion>
    /// Files of one part are versions of each other. A console starts with
    /// one of every part its files name; most have a single part.
    let part: String
    private let contents: Contents

    init(fileName: String, md5: String, size: Int = 512 * 1024, region: String? = nil, regions: Set<GameRegion> = [], part: String = "") {
        self.part = part
        self.region = region
        self.regions = regions
        self.fileName = fileName
        self.size = size
        contents = .md5(md5)
    }

    /// Any file of that size with `marker` in it, for consoles with too
    /// many BIOS versions to list. Taken only when no listed one is found.
    init(fileName: String, containing marker: String, size: Int) {
        region = nil
        regions = []
        part = ""
        self.fileName = fileName
        self.size = size
        contents = .marker(marker)
    }

    /// A zip with `member` in it. Collections pack it with different
    /// versions of the other files, so neither size nor checksum is fixed.
    init(fileName: String, archiveContaining member: String) {
        self.fileName = fileName
        size = nil
        region = nil
        regions = []
        part = ""
        contents = .archive(member: member)
    }

    /// Any version of a file that starts with `header`. Taken only when
    /// nothing better is found.
    init(fileName: String, startingWith header: String) {
        self.fileName = fileName
        size = nil
        region = nil
        regions = []
        part = ""
        contents = .header(header)
    }

    /// A folder with `member` in it, copied whole.
    init(folderName: String, member: String) {
        fileName = folderName
        size = nil
        region = nil
        regions = []
        part = ""
        contents = .folder(member: member)
    }

    /// A text file with `text` in it, of any length.
    init(fileName: String, containingText text: String, part: String = "") {
        self.part = part
        self.fileName = fileName
        size = nil
        region = nil
        regions = []
        contents = .text(text)
    }

    /// A list of keys with the one of that SHA-256 in it. The user may bring it
    /// as a text file, or as a dump of `dumpSize` bytes from the console.
    init(fileName: String, keyWithHash hash: String, dumpSize: Int? = nil, part: String = "") {
        self.part = part
        self.fileName = fileName
        size = nil
        region = nil
        regions = []
        contents = .keys(hash: hash, dumpSize: dumpSize)
    }

    /// Whether more can be added to it once it is there.
    var isKeyList: Bool {
        if case .keys = contents { true } else { false }
    }

    /// The keys in a file of the user's; nil for one without any, and for
    /// what is no list of keys.
    func keys(in data: Data) -> ConsoleKeyList? {
        guard case .keys(let hash, let dumpSize) = contents, data.count <= ConsoleKeyList.maximumSize else { return nil }
        let list = data.count == dumpSize ? ConsoleKeyList(dump: data, keyWithHash: hash) : ConsoleKeyList(text: data)
        return list.keys.isEmpty ? nil : list
    }

    var isFolder: Bool {
        switch contents {
        case .folder: true
        case .md5, .marker, .archive, .header, .text, .keys: false
        }
    }

    /// Whether `folder` is this one, with everything in it.
    func isComplete(_ folder: URL, on files: FileSystem) -> Bool {
        switch contents {
        case .folder(let member):
            files.fileExists(atPath: folder.appendingPathComponent(member).path)
        case .md5, .marker, .archive, .header, .text, .keys: false
        }
    }

    var isArchive: Bool {
        if case .archive = contents { true } else { false }
    }

    /// Whether a file is worth reading. One the user picked may be called
    /// anything.
    func mayBe(_ file: URL, size fileSize: Int, isPicked: Bool) -> Bool {
        guard !isFolder else { return false }
        if let size { return fileSize == size }
        if case .keys(_, let dumpSize) = contents, isPicked {
            return fileSize == dumpSize
                || (fileSize <= ConsoleKeyList.maximumSize && ConsoleKeyList.fileTypes.contains(file.pathExtension.lowercased()))
        }
        return isPicked
            ? file.pathExtension.lowercased() == (fileName as NSString).pathExtension.lowercased()
            : file.lastPathComponent.lowercased() == (fileName as NSString).lastPathComponent.lowercased()
    }

    /// Whether it runs games of `region`; nil when that is not known.
    func fits(_ region: GameRegion?) -> Bool {
        region.map { regions.isEmpty || regions.contains($0) } ?? true
    }

    var isFallback: Bool {
        switch contents {
        case .marker, .header: true
        case .md5, .archive, .folder, .text, .keys: false
        }
    }

    func matches(_ data: Data) -> Bool {
        if let size, data.count != size { return false }
        switch contents {
        // A zip lists its files' names in the clear.
        case .archive(let member): return data.starts(with: Data("PK".utf8)) && data.range(of: Data(member.utf8)) != nil
        case .md5(let md5): return Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() == md5
        case .header(let header): return data.starts(with: Data(header.utf8))
        case .keys(let hash, _): return keys(in: data)?.contains(hash: hash) == true
        case .folder: return false
        case .marker(let text), .text(let text): return data.range(of: Data(text.utf8)) != nil
        }
    }
}

/// The BIOS files in the player's system folder. OmniEmu ships and downloads
/// none: it copies the user's own.
protocol LibretroFirmwareStore: Sendable {
    /// One version of every part is there.
    func isReady(_ system: LibretroSystem) -> Bool
    /// The same, of versions that run games of `region`.
    func isReady(_ system: LibretroSystem, for region: GameRegion?) -> Bool
    /// The BIOS files among `picked` files and folders, with what they are.
    /// Blocks on disk I/O.
    func recognized(in picked: [URL], for system: LibretroSystem) -> [RecognizedFirmware]
    /// Copies the files `system` still lacks from the media directories, or
    /// from a "bios" folder in or beside one. Blocks on disk I/O.
    func collect(for system: LibretroSystem, near directories: [URL])
    /// The versions of `system`'s files that are there.
    func installed(for system: LibretroSystem) -> [LibretroFirmware]
    /// Copies the BIOS files among `picked` files and folders; false when
    /// there is none. Others may still be missing. Blocks on disk I/O.
    func add(_ picked: [URL], for system: LibretroSystem) -> Bool
}

/// A BIOS file of the user's.
struct RecognizedFirmware: Equatable, Sendable {
    /// The file, or the folder for one that is a folder.
    let url: URL
    let firmware: LibretroFirmware
}

struct LibretroFirmwareStoreImpl: LibretroFirmwareStore {
    let directory: URL
    let files: FileSystem & FileDescribing & FileRelocating

    func isReady(_ system: LibretroSystem) -> Bool {
        isReady(system, for: nil)
    }

    func collect(for system: LibretroSystem, near directories: [URL]) {
        let folders = directories + system.firmwareFolders.map {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
        }
        copy(for: system, from: folders.flatMap(Self.searchFolders))
    }

    func installed(for system: LibretroSystem) -> [LibretroFirmware] {
        system.firmware.filter(isInstalled)
    }

    func isReady(_ system: LibretroSystem, for region: GameRegion?) -> Bool {
        system.isComplete(with: installed(for: system), for: region)
    }

    func add(_ picked: [URL], for system: LibretroSystem) -> Bool {
        let places = Self.places(of: picked)
        let hasAddedKeys = system.firmware.filter(\.isKeyList).map { addKeys(to: $0, from: places) }.contains(true)
        copy(for: system, from: places)
        let found = recognized(in: picked, for: system)
        // One that was there already counts too.
        return hasAddedKeys || (!found.isEmpty && (isReady(system) || found.contains { isInstalled($0.firmware) }))
    }

    func recognized(in picked: [URL], for system: LibretroSystem) -> [RecognizedFirmware] {
        let places = Self.places(of: picked)
        let folders = system.firmware.compactMap { firmware in
            folder(firmware, in: places).map { RecognizedFirmware(url: $0, firmware: firmware) }
        }
        let single = places.flatMap { candidates(at: $0, for: system.firmware) }.compactMap { file in
            (try? files.readData(from: file)).flatMap { data in
                // The listed versions come before "any other".
                (system.firmware.first { !$0.isFallback && $0.matches(data) } ?? system.firmware.first { $0.matches(data) })
                    .map { RecognizedFirmware(url: file, firmware: $0) }
            }
        }
        return folders + single
    }

    private static func places(of picked: [URL]) -> [URL] {
        picked.flatMap { [$0, $0.appendingPathComponent("bios", isDirectory: true)] }
    }

    /// Adds the keys in the user's files to the ones that are there: every disc
    /// has its own. False when that still leaves out the console's.
    private func addKeys(to firmware: LibretroFirmware, from places: [URL]) -> Bool {
        let picked = places.flatMap { candidates(at: $0, for: [firmware]) }
            .compactMap { (try? files.readData(from: $0)).flatMap(firmware.keys) }
        guard !picked.isEmpty else { return false }
        let file = url(of: firmware)
        var all = (try? files.readData(from: file)).flatMap(firmware.keys) ?? ConsoleKeyList(text: Data())
        let known = all
        picked.forEach { all.add($0) }
        guard firmware.matches(all.text) else { return false }
        guard all != known else { return true }
        do {
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.writeData(all.text, to: file, options: .atomic)
            return true
        } catch {
            NSLog("OmniEmu: cannot add keys to %@: %@", file.path, error.localizedDescription)
            return false
        }
    }

    /// `places` are files, or folders to look for files in.
    private func copy(for system: LibretroSystem, from places: [URL]) {
        system.firmware.filter { !isInstalled($0) }.forEach { copyFolder($0, from: places) }
        copy(system.firmware.filter { !$0.isFallback }, from: places)
        guard !isReady(system) else { return }
        copy(system.firmware.filter(\.isFallback), from: places)
    }

    /// The first complete copy of a folder that is in `places` or is one.
    private func folder(_ firmware: LibretroFirmware, in places: [URL]) -> URL? {
        guard firmware.isFolder else { return nil }
        let name = (firmware.fileName as NSString).lastPathComponent
        return places.lazy
            .flatMap { [$0.appendingPathComponent(name, isDirectory: true), $0] }
            .first { firmware.isComplete($0, on: files) }
    }

    private func copyFolder(_ firmware: LibretroFirmware, from places: [URL]) {
        guard let source = folder(firmware, in: places) else { return }
        let destination = url(of: firmware)
        // Moved into place whole, so a copy cut short never counts as one.
        let partial = destination.appendingPathExtension("partial")
        do {
            try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if files.fileExists(atPath: partial.path) { try files.removeItem(at: partial) }
            try files.copyItem(at: source, to: partial)
            // The core leaves an empty folder behind without its software.
            if files.fileExists(atPath: destination.path) {
                try files.replaceItem(at: destination, with: partial)
            } else {
                try files.moveItem(at: partial, to: destination)
            }
        } catch {
            NSLog("OmniEmu: cannot copy the BIOS folder %@: %@", source.path, error.localizedDescription)
        }
    }

    private func copy(_ firmware: [LibretroFirmware], from places: [URL]) {
        var missing = firmware.filter { !$0.isFolder && !isInstalled($0) }
        var searched: Set<URL> = []
        for place in places where !missing.isEmpty && searched.insert(place).inserted {
            for file in candidates(at: place, for: missing) {
                guard let contents = try? files.readData(from: file) else { continue }
                guard let match = missing.first(where: { $0.matches(contents) }) else { continue }
                do {
                    let destination = url(of: match)
                    try files.createDirectory(
                        at: destination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try files.writeData(match.keys(in: contents)?.text ?? contents, to: destination, options: .atomic)
                    // Another version may go by the same file name.
                    missing.removeAll { $0.fileName == match.fileName }
                } catch {
                    NSLog("OmniEmu: cannot copy the BIOS %@: %@", file.path, error.localizedDescription)
                }
            }
        }
    }

    private static func searchFolders(near directory: URL) -> [URL] {
        let directory = directory.standardizedFileURL
        return [
            directory,
            directory.appendingPathComponent("bios", isDirectory: true),
            directory.deletingLastPathComponent().appendingPathComponent("bios", isDirectory: true),
        ]
    }

    private func candidates(at place: URL, for firmware: [LibretroFirmware]) -> [URL] {
        // Fails for a file, which then stands for itself.
        let contents = try? files.describeContents(of: place)
        return (contents ?? [try? files.describe(place)].compactMap { $0 })
            .filter { file in
                !file.isDirectory && firmware.contains { $0.mayBe(file.url, size: Int(file.size), isPicked: contents == nil) }
            }
            .map(\.url)
    }

    private func isInstalled(_ firmware: LibretroFirmware) -> Bool {
        let file = url(of: firmware)
        // The core makes an empty list itself.
        if firmware.isKeyList { return (try? files.readData(from: file)).map(firmware.matches) ?? false }
        return firmware.isFolder ? firmware.isComplete(file, on: files) : files.fileExists(atPath: file.path)
    }

    private func url(of firmware: LibretroFirmware) -> URL {
        directory.appendingPathComponent(firmware.fileName)
    }
}
