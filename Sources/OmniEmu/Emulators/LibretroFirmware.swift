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
    private let contents: Contents

    init(fileName: String, md5: String, size: Int = 512 * 1024, region: String? = nil, regions: Set<GameRegion> = []) {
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
        contents = .archive(member: member)
    }

    /// Any version of a file that starts with `header`. Taken only when
    /// nothing better is found.
    init(fileName: String, startingWith header: String) {
        self.fileName = fileName
        size = nil
        region = nil
        regions = []
        contents = .header(header)
    }

    /// A folder with `member` in it, copied whole.
    init(folderName: String, member: String) {
        fileName = folderName
        size = nil
        region = nil
        regions = []
        contents = .folder(member: member)
    }

    /// The file that tells such a folder is complete.
    var folderMember: String? {
        if case .folder(let member) = contents { member } else { nil }
    }

    var isArchive: Bool {
        if case .archive = contents { true } else { false }
    }

    /// Whether a file is worth reading. One the user picked may be called
    /// anything.
    func mayBe(_ file: URL, size fileSize: Int, isPicked: Bool) -> Bool {
        guard folderMember == nil else { return false }
        if let size { return fileSize == size }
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
        case .md5, .archive, .folder: false
        }
    }

    func matches(_ data: Data) -> Bool {
        if let size, data.count != size { return false }
        switch contents {
        // A zip lists its files' names in the clear.
        case .archive(let member): return data.starts(with: Data("PK".utf8)) && data.range(of: Data(member.utf8)) != nil
        case .md5(let md5): return Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined() == md5
        case .header(let header): return data.starts(with: Data(header.utf8))
        case .folder: return false
        case .marker(let marker): return data.range(of: Data(marker.utf8)) != nil
        }
    }
}

/// The BIOS files in the player's system folder. OmniEmu ships and downloads
/// none: it copies the user's own.
protocol LibretroFirmwareStore: Sendable {
    /// One of the versions is there.
    func isReady(_ system: LibretroSystem) -> Bool
    /// One of the versions that are there runs games of `region`.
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
    /// there is none. Blocks on disk I/O.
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
        system.firmware.isEmpty || system.firmware.contains(where: isInstalled)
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
        system.firmware.isEmpty || installed(for: system).contains { $0.fits(region) }
    }

    func add(_ picked: [URL], for system: LibretroSystem) -> Bool {
        copy(for: system, from: Self.places(of: picked))
        // One that was there already counts too.
        return isReady(system) && !recognized(in: picked, for: system).isEmpty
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

    /// `places` are files, or folders to look for files in.
    private func copy(for system: LibretroSystem, from places: [URL]) {
        system.firmware.filter { !isInstalled($0) }.forEach { copyFolder($0, from: places) }
        copy(system.firmware.filter { !$0.isFallback }, from: places)
        guard !isReady(system) else { return }
        copy(system.firmware.filter(\.isFallback), from: places)
    }

    /// The first complete copy of a folder that is in `places` or is one.
    private func folder(_ firmware: LibretroFirmware, in places: [URL]) -> URL? {
        guard let member = firmware.folderMember else { return nil }
        let name = (firmware.fileName as NSString).lastPathComponent
        return places.lazy
            .flatMap { [$0.appendingPathComponent(name, isDirectory: true), $0] }
            .first { files.fileExists(atPath: $0.appendingPathComponent(member).path) }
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
        var missing = firmware.filter { $0.folderMember == nil && !isInstalled($0) }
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
                    try files.writeData(contents, to: destination, options: .atomic)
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
        return files.fileExists(atPath: (firmware.folderMember.map(file.appendingPathComponent) ?? file).path)
    }

    private func url(of firmware: LibretroFirmware) -> URL {
        directory.appendingPathComponent(firmware.fileName)
    }
}
