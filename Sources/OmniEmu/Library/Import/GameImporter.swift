import Foundation

/// Copies dropped games into a console's folder.
protocol GameImporting: Sendable {
    /// Leaves nothing behind when it fails or its task is cancelled.
    /// - Parameter known: Files of the console's games elsewhere, which the
    ///   game may be one of.
    /// Blocks on disk I/O.
    func copy(
        _ game: DroppedGame, as job: GameImportJob, known: [URL], progress: @Sendable (LocalCopyProgress) -> Void
    ) throws -> GameImportOutcome
}

/// Where and how one game is stored.
struct GameImportJob: Equatable, Sendable {
    let folder: URL
    /// Sets go by their exact names, all in one folder.
    let keepsName: Bool
    /// The type to store a single file under; nil keeps its own.
    let fileType: String?

    /// The numbers a game may take when its name is in use. Sets have only
    /// their own name.
    var numbers: ClosedRange<Int> { keepsName ? 1 ... 1 : 1 ... 999 }
}

enum GameImportOutcome: Equatable, Sendable {
    /// At the file or folder a player opens.
    case stored(URL)
    case alreadyThere(URL)

    var url: URL {
        switch self {
        case .stored(let url), .alreadyThere(let url): url
        }
    }
}

enum GameImportError: LocalizedError, Equatable {
    case notEnoughSpace(needed: Int64, free: Int64)
    /// Another version by the name this one must keep.
    case nameTaken(String)

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let needed, let free):
            let needed = ByteCountFormatter.string(fromByteCount: needed, countStyle: .file)
            let free = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
            return String(localized: "There is not enough space: the game needs \(needed), and \(free) are free.")
        case .nameTaken(let name):
            return String(localized: "The folder already has another version called “\(name)”, and this one cannot be renamed.")
        }
    }
}

struct GameImporterImpl: GameImporting {
    typealias Disk = GameCopyingDisk & FilePartReading

    /// The scans skip hidden folders, so nothing half copied is listed.
    static let stagingPrefix = ".omniemu-incoming-"
    /// Left free on the disk.
    static let reserve: Int64 = 200 << 20

    let disk: Disk
    let freeSpace: @Sendable (URL) -> Int64
    let isRemote: @Sendable (URL) -> Bool

    func copy(
        _ game: DroppedGame, as job: GameImportJob, known: [URL], progress: @Sendable (LocalCopyProgress) -> Void
    ) throws -> GameImportOutcome {
        let plan = StoragePlan(game: game, job: job, text: { try? disk.readData(from: $0) })
        if let place = try existing(plan, game: game, job: job, known: known) { return .alreadyThere(place) }
        try disk.createDirectory(at: job.folder, withIntermediateDirectories: true)
        removeLeftovers(in: job.folder)
        let free = freeSpace(job.folder)
        guard free >= game.files.size + Self.reserve else {
            throw GameImportError.notEnoughSpace(needed: game.files.size, free: free)
        }
        let staging = job.folder.appendingPathComponent(Self.stagingPrefix + UUID().uuidString, isDirectory: true)
        defer { try? disk.removeItem(at: staging) }
        let number = try freeNumber(for: plan, of: game, in: job)
        try game.files.copy(to: staging, on: disk, renaming: { plan.path(for: $0, number: number) }, progress: progress)
        try Task.checkCancellation()
        try moveIn(plan.topNames(number: number), from: staging, to: job.folder)
        return .stored(plan.entry(in: job.folder, number: number))
    }

    /// Each file or folder appears whole. When one cannot, those before it
    /// go again.
    private func moveIn(_ names: [(name: String, isFolder: Bool)], from staging: URL, to folder: URL) throws {
        var moved: [URL] = []
        do {
            for item in names {
                let target = folder.appendingPathComponent(item.name, isDirectory: item.isFolder)
                try disk.moveItem(at: staging.appendingPathComponent(item.name, isDirectory: item.isFolder), to: target)
                moved.append(target)
            }
        } catch {
            moved.forEach { try? disk.removeItem(at: $0) }
            throw error
        }
    }

    /// The same game, already in the folder or elsewhere in the library.
    private func existing(_ plan: StoragePlan, game: DroppedGame, job: GameImportJob, known: [URL]) throws -> URL? {
        // Dropped from the library's own folder.
        if game.url.path.hasPrefix(job.folder.path + "/") { return game.url }
        if let place = known.first(where: { $0.path == game.url.path }) { return place }
        let comparison = FileComparison(files: disk)
        for number in job.numbers {
            let isTaken = plan.topNames(number: number).contains { exists($0.name, in: job.folder) }
            guard isTaken else { break }
            let isSame = try game.files.files.allSatisfy { file in
                let copy = job.folder.appendingPathComponent(plan.path(for: file.path, number: number), isDirectory: false)
                return try disk.fileExists(atPath: copy.path)
                    && comparison.isSame(game.files.folder.appendingPathComponent(file.path, isDirectory: false), copy)
            }
            if isSame { return plan.entry(in: job.folder, number: number) }
        }
        guard !game.isFolder else { return nil }
        return try known.first { place in
            try place.lastPathComponent.lowercased() == game.url.lastPathComponent.lowercased()
                && disk.fileExists(atPath: place.path)
                && comparison.isSame(game.url, place)
        }
    }

    private func freeNumber(for plan: StoragePlan, of game: DroppedGame, in job: GameImportJob) throws -> Int {
        guard let number = job.numbers.first(where: { number in
            !plan.topNames(number: number).contains { exists($0.name, in: job.folder) }
        }) else { throw GameImportError.nameTaken(game.url.lastPathComponent) }
        return number
    }

    private func exists(_ name: String, in folder: URL) -> Bool {
        disk.fileExists(atPath: folder.appendingPathComponent(name, isDirectory: false).path)
    }

    /// Of a copy OmniEmu did not live to finish. Not on shares, where they
    /// may be another Mac's.
    private func removeLeftovers(in folder: URL) {
        guard !isRemote(folder) else { return }
        for item in (try? disk.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
        where item.lastPathComponent.hasPrefix(Self.stagingPrefix) {
            try? disk.removeItem(at: item)
        }
    }
}

/// How a game's files are laid out in a console's folder: a lone file and a
/// game folder as they are, several files in a folder of their own.
private struct StoragePlan {
    private enum Shape { case flat, wrapped, folder }

    private let shape: Shape
    private let entryName: String
    private let stem: String
    private let fileType: String?
    private let paths: [String]
    /// Names the entry file calls the others by, which must stay.
    private let named: String

    init(game: DroppedGame, job: GameImportJob, text: (URL) -> Data?) {
        entryName = game.url.lastPathComponent
        stem = game.name
        paths = game.files.files.map(\.path)
        shape = game.isFolder ? .folder : paths.count > 1 && !job.keepsName ? .wrapped : .flat
        fileType = shape == .folder ? nil : job.fileType
        named = ["cue", "gdi"].contains(game.url.pathExtension.lowercased())
            ? text(game.url).map { String(decoding: $0, as: UTF8.self).lowercased() } ?? "" : ""
    }

    func path(for path: String, number: Int) -> String {
        switch shape {
        case .folder:
            let rest = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
            return ([numbered(entryName, number)] + rest.map(String.init)).joined(separator: "/")
        case .flat: return renamed(path, number: number)
        case .wrapped: return path.isEmpty ? path : "\(numbered(stem, number))/\(renamed(path, number: number))"
        }
    }

    /// The library tells games apart by the names of the files players open,
    /// so a second one needs a name of its own, and what goes by it too.
    private func renamed(_ path: String, number: Int) -> String {
        let type = (path as NSString).pathExtension
        guard (path as NSString).deletingPathExtension == stem,
              path == entryName || !named.contains(path.lowercased()) else { return path }
        let newType = path == entryName ? fileType ?? type : type
        return newType.isEmpty ? numbered(stem, number) : "\(numbered(stem, number)).\(newType)"
    }

    private func numbered(_ name: String, _ number: Int) -> String { number > 1 ? "\(name) \(number)" : name }

    /// What appears directly in the console's folder.
    func topNames(number: Int) -> [(name: String, isFolder: Bool)] {
        switch shape {
        case .folder: return [(numbered(entryName, number), true)]
        case .wrapped: return [(numbered(stem, number), true)]
        case .flat:
            var seen = Set<String>()
            return paths.compactMap { path in
                let parts = self.path(for: path, number: number).split(separator: "/", maxSplits: 1).map(String.init)
                guard let first = parts.first, seen.insert(first).inserted else { return nil }
                return (first, parts.count > 1)
            }
        }
    }

    func entry(in folder: URL, number: Int) -> URL {
        folder.appendingPathComponent(path(for: entryName, number: number), isDirectory: shape == .folder)
    }
}
