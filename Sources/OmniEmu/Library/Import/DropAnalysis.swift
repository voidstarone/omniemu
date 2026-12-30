import Foundation

/// A game among dropped files, with every file it consists of.
struct DroppedGame: Equatable, Sendable {
    /// What a player opens: a file, or the folder of a game that is one.
    let url: URL
    let files: GameFileSet
    let isFolder: Bool
    let detected: DetectedGame

    /// Without the file type.
    var name: String { isFolder ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }
    var region: GameRegion? { detected.region ?? GameRegion(fileName: url.lastPathComponent) }
}

/// A dropped BIOS file.
struct DroppedBIOS: Equatable, Sendable {
    let consoleKey: String
    let file: RecognizedFirmware
}

/// What a drop holds.
struct DropAnalysis: Sendable {
    var games: [DroppedGame] = []
    var bios: [DroppedBIOS] = []
    /// PlayStation 3 packages, which RPCS3 installs itself.
    var packages: [URL] = []
    /// Dropped, but nothing OmniEmu knows.
    var unsupported: [URL] = []
    /// What went wrong with files that could not be read whole.
    var problems: [String] = []
}

/// Sorts dropped files and folders. Blocks on disk I/O.
protocol DropAnalyzing: Sendable {
    func analyze(_ urls: [URL]) throws -> DropAnalysis
}

struct DropAnalyzerImpl: DropAnalyzing {
    /// How far into a dropped folder games are looked for.
    private static let searchDepth = 4
    private static let packageType = "pkg"

    let detector: GameDetecting
    let firmware: LibretroFirmwareStore
    let sets: ArcadeSetNaming
    let files: FileSystem & FileDescribing

    func analyze(_ urls: [URL]) throws -> DropAnalysis {
        var analysis = DropAnalysis()
        var candidates: [Candidate] = []
        for url in urls {
            try Task.checkCancellation()
            // Resolves nothing for a link: what it leads to stays put.
            guard let description = try? files.describe(url.resolvingSymlinksInPath()) else {
                analysis.problems.append(String(localized: "“\(url.lastPathComponent)” could not be read."))
                continue
            }
            let place = description.url
            if description.isDirectory {
                let found = try candidatesInFolder(place, depth: 0)
                if found.isEmpty { analysis.unsupported.append(url) }
                candidates += found
            } else {
                candidates.append(Candidate(url: place, isDropped: true))
            }
        }
        try sort(replacingTracks(in: candidates), into: &analysis)
        return analysis
    }

    private struct Candidate {
        let url: URL
        /// By itself, not in a folder: the user hears when it is no game.
        let isDropped: Bool
        /// A game that is a folder, for this console.
        var folderConsole: String?
    }

    // MARK: - Finding

    private func candidatesInFolder(_ folder: URL, depth: Int) throws -> [Candidate] {
        try Task.checkCancellation()
        if PS4GameScannerImpl.isGameFolder(folder, fs: files) {
            return [Candidate(url: folder, isDropped: true, folderConsole: PS4GameScannerImpl.console.key)]
        }
        if PS3GameScannerImpl.isGameFolder(folder, fs: files) {
            return [Candidate(url: folder, isDropped: true, folderConsole: RPCS3Provider.console.key)]
        }
        if Xbox360GameScannerImpl.isGameFolder(folder, fs: files) {
            return [Candidate(url: folder, isDropped: true, folderConsole: MacXenosProvider.console.key)]
        }
        if let title = WiiUTitleFolder(at: folder, fs: files) {
            // An update has a program in it too, which is no game.
            return title.isGame ? [Candidate(url: folder, isDropped: true, folderConsole: CemuProvider.console.key)] : []
        }
        if isDOSGame(folder) {
            return [Candidate(url: folder, isDropped: true, folderConsole: DOSGameScannerImpl.console.key)]
        }
        if let bios = biosFolder(folder) { return [bios] }
        guard depth < Self.searchDepth else { return [] }
        return try files.describeContents(of: folder)
            .filter { !$0.url.lastPathComponent.hasPrefix(".") }
            .sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
            .flatMap { entry -> [Candidate] in
                if entry.isDirectory { return try candidatesInFolder(entry.url, depth: depth + 1) }
                return entry.isRegularFile ? [Candidate(url: entry.url, isDropped: false)] : []
            }
    }

    /// With a program right in it. One further down may be anything in a
    /// folder of folders.
    private func isDOSGame(_ folder: URL) -> Bool {
        DOSGameTree.listing(of: folder, fs: files).files.contains { path in
            path.count == 1 && DOSProgramPicker.programExtensions.contains((path[0] as NSString).pathExtension.lowercased())
        }
    }

    private func biosFolder(_ folder: URL) -> Candidate? {
        for system in LibretroSystem.all {
            if system.firmware.contains(where: { $0.isComplete(folder, on: files) }) {
                return Candidate(url: folder, isDropped: true)
            }
        }
        return nil
    }

    // MARK: - Files that belong together

    /// Leaves one candidate per game: playlists become the discs they name,
    /// tracks the cue sheet or GDI file naming them, dropped or beside them.
    private func replacingTracks(in candidates: [Candidate]) throws -> [Candidate] {
        var opened: [Candidate] = []
        var seen = Set<String>()
        func open(_ candidate: Candidate) {
            if seen.insert(candidate.url.path).inserted { opened.append(candidate) }
        }
        var sheets: [URL: [URL]] = [:]
        for candidate in candidates {
            try Task.checkCancellation()
            guard candidate.folderConsole == nil else {
                open(candidate)
                continue
            }
            let folder = candidate.url.deletingLastPathComponent()
            switch candidate.url.pathExtension.lowercased() {
            case "m3u", "m3u8":
                let named = GameFileSet.playlistEntries(in: text(of: candidate.url)).map { folder.appendingPathComponent($0, isDirectory: false) }
                    .filter { files.fileExists(atPath: $0.path) }
                named.forEach { open(Candidate(url: $0, isDropped: false)) }
                if named.isEmpty { open(candidate) }
            case "bin", "img", "iso", "wav", "raw", "mp3", "ogg", "flac":
                if sheets[folder] == nil { sheets[folder] = sheetsIn(folder) }
                let owner = sheets[folder]?.first { sheet in
                    tracks(of: sheet).contains { $0.path.lowercased() == candidate.url.path.lowercased() }
                }
                open(owner.map { Candidate(url: $0, isDropped: candidate.isDropped) } ?? candidate)
            default:
                open(candidate)
            }
        }
        return opened
    }

    private func sheetsIn(_ folder: URL) -> [URL] {
        ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { ["cue", "gdi"].contains($0.pathExtension.lowercased()) }
    }

    private func tracks(of sheet: URL) -> [URL] {
        let names = sheet.pathExtension.lowercased() == "gdi"
            ? GameFileSet.gdiTracks(in: text(of: sheet)) : CueSheet.referencedFiles(in: text(of: sheet))
        return names.map { sheet.deletingLastPathComponent().appendingPathComponent($0, isDirectory: false) }
    }

    private func text(of file: URL) -> String {
        (try? files.readData(from: file)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: - Telling what they are

    private func sort(_ candidates: [Candidate], into analysis: inout DropAnalysis) throws {
        var found: [DroppedGame] = []
        for candidate in candidates {
            try Task.checkCancellation()
            if candidate.url.pathExtension.lowercased() == Self.packageType {
                analysis.packages.append(candidate.url)
            } else if candidate.folderConsole == nil, let bios = bios(at: candidate.url) {
                analysis.bios.append(bios)
            } else if let detected = candidate.folderConsole.map({ .certain($0) }) ?? detector.detect(candidate.url) {
                do {
                    found.append(try game(candidate, detected: detected))
                } catch GameFileSet.Failure.scattered {
                    analysis.problems.append(String(localized: "“\(candidate.url.lastPathComponent)” names files outside its own folder."))
                } catch let error as CancellationError {
                    throw error
                } catch {
                    analysis.problems.append("\(candidate.url.lastPathComponent): \(error.localizedDescription)")
                }
            } else if candidate.isDropped {
                analysis.unsupported.append(candidate.url)
            }
        }
        // Saves, patches and disk images that came along with a game.
        let taken = Set(found.flatMap { game in
            game.files.files.map { game.files.folder.appendingPathComponent($0.path, isDirectory: false).path }
        })
        analysis.games = found.filter { game in
            !found.contains { other in
                other != game && other.files.files.contains {
                    other.files.folder.appendingPathComponent($0.path, isDirectory: false).path == game.url.path
                }
            }
        }
        analysis.unsupported.removeAll { taken.contains($0.resolvingSymlinksInPath().path) }
    }

    private func game(_ candidate: Candidate, detected: DetectedGame) throws -> DroppedGame {
        // Arcade sets keep their hard disk images in a folder named alike.
        let isSet = detected.consoles.contains(MAMELauncher.arcadeConsoleKey) || detected.consoles.contains("neogeo")
        let name = candidate.url.deletingPathExtension().lastPathComponent
        return DroppedGame(
            url: candidate.url,
            files: try GameFileSet(game: candidate.url, folderNames: isSet ? [name] : [], on: files),
            isFolder: candidate.folderConsole != nil,
            detected: detected
        )
    }

    private func bios(at url: URL) -> DroppedBIOS? {
        guard let file = try? files.describe(url) else { return nil }
        for system in LibretroSystem.all where Self.isWorthReading(file, for: system) {
            let found = firmware.recognized(in: [url], for: system).first { item in
                // Merged sets hold the BIOS too; only its own name tells.
                !item.firmware.isArchive || system.isFirmware(item.url)
            }
            if let found { return DroppedBIOS(consoleKey: system.console.key, file: found) }
        }
        if let other = otherVersion(file) { return other }
        let name = url.deletingPathExtension().lastPathComponent
        guard url.pathExtension.lowercased() == "zip", sets.isArcadeBIOS(name) else { return nil }
        return DroppedBIOS(
            consoleKey: MAMELauncher.arcadeConsoleKey,
            file: RecognizedFirmware(url: url, firmware: LibretroFirmware(fileName: url.lastPathComponent, archiveContaining: ""))
        )
    }

    /// Reading is whole files at a time: not for a game of gigabytes.
    private static func isWorthReading(_ file: FileDescription, for system: LibretroSystem) -> Bool {
        if file.isDirectory { return system.firmware.contains(where: \.isFolder) }
        return system.isFirmware(file.url) || system.firmware.contains { item in
            item.size.map { Int64($0) == file.size } ?? (!item.isArchive && item.mayBe(file.url, size: Int(file.size), isPicked: true))
        }
    }

    /// Versions the built-in player cannot use, but an installed emulator can.
    private func otherVersion(_ file: FileDescription) -> DroppedBIOS? {
        guard file.isRegularFile else { return nil }
        let places = EmulatorBackend.all.compactMap(\.biosFolder).filter { $0.sizes.contains(file.size) }
        guard !places.isEmpty, let data = try? files.readData(from: file.url) else { return nil }
        for place in places {
            guard let marker = place.markers.first(where: { data.range(of: Data($0.utf8)) != nil }) else { continue }
            return DroppedBIOS(consoleKey: place.consoleKey, file: RecognizedFirmware(
                url: file.url,
                firmware: LibretroFirmware(fileName: file.url.lastPathComponent, containing: marker, size: data.count)
            ))
        }
        return nil
    }
}
