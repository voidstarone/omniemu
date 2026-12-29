import FileAccess
import Foundation

/// The files of one DOS game's C: drive that matter for choosing what to
/// run. Paths are DOS path components relative to `root`.
public struct DOSGameListing: Equatable, Sendable {
    /// Folders between the drive root and the game's own root: an archive
    /// holding a single "GTA8/" folder has `["GTA8"]`, so the game lists
    /// from inside it while C: stays the archive's top level.
    public var root: [String]
    /// Files directly in the game root (one component) and in its direct
    /// subfolders (two components).
    public var files: [[String]]

    public init(root: [String], files: [[String]]) {
        self.root = root
        self.files = files
    }
}

/// What a DOS launch runs once C: is mounted.
public struct DOSLaunchPlan: Equatable, Sendable {
    public enum Program: Equatable, Sendable {
        /// The game itself.
        case run([String])
        /// The game's installer: the archive holds install files only.
        /// Once it has run, the installed game outranks it.
        case install([String])
        /// Nothing clear to run: leave the user at the C:\> prompt.
        case prompt
    }

    /// Program path relative to the drive root.
    public var program: Program
    /// A CD image to mount as D:, relative to the drive root.
    public var cdImage: [String]?

    public init(program: Program, cdImage: [String]? = nil) {
        self.program = program
        self.cdImage = cdImage
    }
}

/// Chooses a DOS game's program from its files by name: a program named
/// like the game, or like the folder it sits in, beats one that is not;
/// a launcher batch file in the game root beats a bare executable; setup,
/// installer and helper programs never count as the game. Pure, so the
/// heuristics are testable without disks.
public enum DOSProgramPicker {
    public nonisolated static let programExtensions: Set<String> = ["exe", "com", "bat"]
    public nonisolated static let cdImageExtensions: Set<String> = ["cue", "iso"]

    /// Helpers shipped beside games: DOS extenders, VESA drivers, setup
    /// and support tools. Matched on the normalized base name.
    private nonisolated static let helperNames: Set<String> = [
        "deice", "dos4gw", "dos32a", "pmodew", "cwsdpmi", "univbe", "bootdisk",
        "info", "readme", "catalog", "order", "commit", "config", "patch",
        "mouse", "vesa", "sound", "soundset", "sndsetup", "setsound", "setmain",
        "setblast", "unzip", "pkunzip", "pkzip", "lha", "arj",
    ]
    private nonisolated static let helperPrefixes = ["setup", "install", "instal", "uninst"]
    private nonisolated static let helperFragments = ["help"]

    public nonisolated static func plan(for listing: DOSGameListing, gameName: String) -> DOSLaunchPlan {
        let cdImage = firstCDImage(in: listing.files).map { listing.root + $0 }
        let ranked = listing.files
            .filter(isProgram)
            .filter { !isHelper($0) }
            .map { (path: $0, score: score($0, gameName: gameName)) }
            .sorted { $0.score > $1.score }
        let installer = listing.files.first { $0.count == 1 && isProgram($0) && isInstaller($0) }

        let best = ranked.first
        let bestIsNamed = (best?.score ?? 0) >= namedScore
        let program: DOSLaunchPlan.Program
        if let installer, !bestIsNamed {
            program = .install(listing.root + installer)
        } else if let best, ranked.count == 1 || ranked[1].score < best.score {
            program = .run(listing.root + best.path)
        } else {
            program = .prompt
        }
        return DOSLaunchPlan(program: program, cdImage: cdImage)
    }

    // MARK: - Scoring

    /// The least score a program named like the game or its folder gets.
    private nonisolated static let namedScore = 4

    private nonisolated static func score(_ path: [String], gameName: String) -> Int {
        let base = baseName(path)
        var score = 0
        // One name match counts, not both: "DUKE3D/DUKE3D.EXE" must not
        // outrank the "DUKE3D.BAT" launcher that runs it.
        if related(base, normalized(gameName)) || named(normalized(gameName), containing: base) {
            score += namedScore + 1
        } else if path.count == 2, related(base, normalized(path[0])) {
            score += namedScore
        }
        if path.count == 1 {
            score += 1
            // Launcher batch files ("DUKE3D.BAT", "GTA.BAT") set up the
            // game's directory and switches before running it.
            if pathExtension(path) == "bat" {
                score += 2
            }
        }
        return score
    }

    /// One name starts with the other ("doom19s" and "doom"); names under
    /// three characters ("k") never relate.
    private nonisolated static func related(_ a: String, _ b: String) -> Bool {
        guard a.count >= 3, b.count >= 3 else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// A game name that carries a prefix ("DOSBOX_QUAKE") still names its
    /// program ("QUAKE.EXE"); four letters at least, so "dos" or "run"
    /// inside a name never count.
    private nonisolated static func named(_ game: String, containing base: String) -> Bool {
        base.count >= 4 && game.contains(base)
    }

    // MARK: - Names

    private nonisolated static func isProgram(_ path: [String]) -> Bool {
        programExtensions.contains(pathExtension(path))
    }

    private nonisolated static func isInstaller(_ path: [String]) -> Bool {
        let base = baseName(path)
        return base.hasPrefix("install") || base == "instal"
    }

    /// A support program shipped beside the game (an extender, a setup
    /// or help tool), never the game itself.
    public nonisolated static func isHelper(_ path: [String]) -> Bool {
        let base = baseName(path)
        return helperNames.contains(base)
            || helperPrefixes.contains { base.hasPrefix($0) }
            || helperFragments.contains { base.contains($0) }
            || base.isEmpty
    }

    private nonisolated static func firstCDImage(in files: [[String]]) -> [String]? {
        let images = files.filter { cdImageExtensions.contains(pathExtension($0)) }
        // A cue names its tracks; prefer it over a bare iso beside it.
        return images.first { pathExtension($0) == "cue" } ?? images.first
    }

    private nonisolated static func pathExtension(_ path: [String]) -> String {
        (path.last as NSString?)?.pathExtension.lowercased() ?? ""
    }

    private nonisolated static func baseName(_ path: [String]) -> String {
        normalized(((path.last ?? "") as NSString).deletingPathExtension)
    }

    /// Lower-cased letters and digits only, so "Doom_19" and "DOOM19" match.
    private nonisolated static func normalized(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init))
    }
}

/// Reads a DOS game's drive into a `DOSGameListing`.
public enum DOSGameTree {
    /// How many lone wrapper folders are looked through for the game root.
    private nonisolated static let maxWrapperDepth = 3

    public nonisolated static func listing(of driveRoot: URL, fs: FileSystem) -> DOSGameListing {
        var root: [String] = []
        var folder = driveRoot
        var entries = children(of: folder, fs: fs)
        // An archive often wraps the game in one folder ("GTA8/..."):
        // list from inside it.
        while root.count < maxWrapperDepth,
              entries.count == 1,
              let only = entries.first,
              only.isDirectory {
            root.append(only.url.lastPathComponent)
            folder = only.url
            entries = children(of: folder, fs: fs)
        }
        var files: [[String]] = []
        for entry in entries {
            let name = entry.url.lastPathComponent
            if entry.isDirectory {
                for child in children(of: entry.url, fs: fs) where !child.isDirectory {
                    files.append([name, child.url.lastPathComponent])
                }
            } else {
                files.append([name])
            }
        }
        return DOSGameListing(root: root, files: files)
    }

    /// The same listing from an archive's file paths (its central
    /// directory), without unpacking it: lone wrapper folders are looked
    /// through as on disk, hidden and `__MACOSX` entries left out.
    public nonisolated static func listing(paths: [[String]]) -> DOSGameListing {
        // DOS does not tell capitals apart.
        var seen = Set<[String]>()
        var files = paths.filter { path in
            !path.isEmpty && !path.contains { $0 == "__MACOSX" || $0.hasPrefix(".") }
                && seen.insert(path.map { $0.uppercased() }).inserted
        }
        var root: [String] = []
        while root.count < maxWrapperDepth,
              let wrapper = files.first?.first,
              files.allSatisfy({ $0.count > 1 && $0[0] == wrapper }) {
            root.append(wrapper)
            files = files.map { Array($0.dropFirst()) }
        }
        let shallow = files.filter { $0.count <= 2 }.sorted { a, b in
            for (x, y) in zip(a, b) where x != y {
                return x.localizedStandardCompare(y) == .orderedAscending
            }
            return a.count < b.count
        }
        return DOSGameListing(root: root, files: shallow)
    }

    /// Whether `folder` looks like an unpacked DOS game: a program in it,
    /// in a lone wrapper folder, or one folder further down.
    public nonisolated static func isGameFolder(_ folder: URL, fs: FileSystem) -> Bool {
        listing(of: folder, fs: fs).files.contains { path in
            DOSProgramPicker.programExtensions.contains(((path.last ?? "") as NSString).pathExtension.lowercased())
        }
    }

    private nonisolated static func children(of folder: URL, fs: FileSystem) -> [(url: URL, isDirectory: Bool)] {
        let urls = (try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return urls
            // Finder-made archives carry resource forks in __MACOSX.
            .filter { $0.lastPathComponent != "__MACOSX" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { url in
                var isDirectory: ObjCBool = false
                _ = fs.fileExists(atPath: url.path, isDirectory: &isDirectory)
                return (url, isDirectory.boolValue)
            }
    }
}
