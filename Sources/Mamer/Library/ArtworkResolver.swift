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
    private var cache: [CacheKey: URL?] = [:]

    /// Carries every query input: a caller that asks with a parent fallback
    /// must not reuse a nil result cached by a caller that asked without
    /// one. One type builds the key for both lookup and invalidation, so
    /// the two can never drift apart.
    private struct CacheKey: Hashable {
        let emulatorID: String
        let shortName: String
        let parentShortName: String?

        /// True when new artwork for `name` could change this entry's
        /// result: it is the game itself or the parent it falls back to.
        func depends(onEmulatorID id: String, shortName name: String) -> Bool {
            emulatorID == id && (shortName == name || parentShortName == name)
        }
    }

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
        let key = CacheKey(emulatorID: emulatorID, shortName: shortName, parentShortName: parentShortName)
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
        cache = cache.filter { !$0.key.depends(onEmulatorID: emulatorID, shortName: shortName) }
        lock.unlock()
    }

    private func resolve(emulatorID: String, shortName: String, parentShortName: String?) -> URL? {
        var dirs = directoriesByEmulator[emulatorID] ?? []
        // Downloaded artwork is the last-resort source, checked first so a
        // fresh download wins over stale local dirs.
        dirs.insert(paths.downloadedArtworkDirectory.appendingPathComponent(emulatorID).path, at: 0)
        // An image the user picked for the game beats everything.
        dirs.insert(paths.customArtworkDirectory.appendingPathComponent(emulatorID).path, at: 0)

        for dirPath in dirs {
            let dir = URL(fileURLWithPath: (dirPath as NSString).expandingTildeInPath)
            if let url = artwork(inOrBelow: dir, shortName: shortName) {
                return url
            }
            // Clones rarely ship their own artwork; the parent set usually has it.
            if let parent = parentShortName, parent != shortName,
               let url = artwork(inOrBelow: dir, shortName: parent) {
                return url
            }
        }
        return nil
    }

    /// Probes `dir` itself, then the standard MAME subfolders: MAME art
    /// directories hold one flat file per set under them.
    private func artwork(inOrBelow dir: URL, shortName: String) -> URL? {
        if let url = artwork(in: dir, shortName: shortName) {
            return url
        }
        for sub in Self.mameSubdirectories {
            if let url = artwork(in: dir.appendingPathComponent(sub), shortName: shortName) {
                return url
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
