import Foundation

/// Finds artwork for games across per-emulator artwork directories plus the
/// local downloaded-artwork store.
/// MAME conventions: <artdir>/<shortname>/0000.png, <artdir>/<shortname>.png,
/// or a flat file inside a standard subdirectory (snap, titles, marquees, ...).
/// Thread-safe for use from background image loaders.
final class ArtworkResolver: @unchecked Sendable {
    private let directoriesByEmulator: [String: [String]]
    private let paths: AppPaths
    private let fs: FileSystem
    private let lock = NSLock()
    private var cache: [String: URL?] = [:]

    /// Standard MAME artwork subdirectories. A configured directory is often
    /// the MAME root or a volume root, with artwork one level below.
    private static let mameSubdirectories = [
        "snap", "titles", "marquees", "flyers", "cabinets", "artwork_preview",
    ]

    init(artworkDirectories: [String: [String]], paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        self.directoriesByEmulator = artworkDirectories
        self.paths = paths
        self.fs = fs
    }

    func url(emulatorID: String, shortName: String, parentShortName: String? = nil) -> URL? {
        // The key must carry every query input: a caller that asks with a
        // parent fallback must not reuse a nil result cached by a caller
        // that asked without one.
        let key = "\(emulatorID):\(shortName)|\(parentShortName ?? "")"
        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let result = resolve(emulatorID: emulatorID, shortName: shortName, parentShortName: parentShortName)
        lock.lock()
        cache[key] = result
        lock.unlock()
        return result
    }

    func invalidate(emulatorID: String, shortName: String) {
        lock.lock()
        cache.removeValue(forKey: "\(emulatorID):\(shortName)")
        lock.unlock()
    }

    private func resolve(emulatorID: String, shortName: String, parentShortName: String?) -> URL? {
        var dirs = directoriesByEmulator[emulatorID] ?? []
        // Downloaded artwork is the last-resort source, checked first so a
        // fresh download wins over stale local dirs.
        dirs.insert(paths.downloadedArtworkDirectory.appendingPathComponent(emulatorID).path, at: 0)

        for dirPath in dirs {
            let dir = URL(fileURLWithPath: (dirPath as NSString).expandingTildeInPath)
            if let url = artwork(in: dir, shortName: shortName) {
                return url
            }
            // MAME art directories hold one flat file per set under standard
            // subfolders; probe them when the directory itself has no match.
            for sub in Self.mameSubdirectories {
                if let url = artwork(in: dir.appendingPathComponent(sub), shortName: shortName) {
                    return url
                }
            }
            // Clones rarely ship their own artwork; the parent set usually has it.
            if let parent = parentShortName, parent != shortName {
                if let url = artwork(in: dir, shortName: parent) {
                    return url
                }
                for sub in Self.mameSubdirectories {
                    if let url = artwork(in: dir.appendingPathComponent(sub), shortName: parent) {
                        return url
                    }
                }
            }
        }
        return nil
    }

    private func artwork(in dir: URL, shortName: String) -> URL? {
        // <dir>/<shortname>/0000.png
        let folder = dir.appendingPathComponent(shortName)
        let numbered = folder.appendingPathComponent("0000.png")
        if fs.fileExists(atPath: numbered.path) {
            return numbered
        }
        // <dir>/<shortname>/<first image>
        if let contents = try? fs.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
           let first = contents.first(where: { Self.isImage($0) }) {
            return first
        }
        // <dir>/<shortname>.<ext>
        for ext in ["png", "jpg", "jpeg"] {
            let flat = dir.appendingPathComponent(shortName).appendingPathExtension(ext)
            if fs.fileExists(atPath: flat.path) {
                return flat
            }
        }
        return nil
    }

    private static func isImage(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased())
    }
}
