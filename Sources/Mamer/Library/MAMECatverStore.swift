import Foundation

/// Arcade genre categories from catver.ini, the standard external MAME
/// category file ("Fighter / Versus" style). Standalone MAME's `-listxml`
/// carries no category data, so Mamer reads catver.ini — a local copy next
/// to the MAME binary wins, then a one-time network download when allowed —
/// parses the `setname=Category` pairs, and caches them as JSON keyed by
/// MAME version.
@MainActor
final class MAMECatverStore {
    private let executable: String
    private let paths: AppPaths
    private let fs: FileSystem
    private let allowDownload: Bool
    private let versionResolver: MAMEVersionResolver
    private var categoryCache: [String: String]?

    /// Canonical upstream copy, maintained for the current MAME releases.
    nonisolated static let sourceURL = URL(string: "https://raw.githubusercontent.com/AntoPISA/MAME_SupportFiles/main/catver.ini/catver.ini")

    init(
        executable: String,
        paths: AppPaths = .defaultPaths(),
        fs: FileSystem = DefaultFileSystem(),
        allowDownload: Bool = true,
        versionResolver: MAMEVersionResolver = MAMEVersionResolver()
    ) {
        self.executable = executable
        self.paths = paths
        self.fs = fs
        self.allowDownload = allowDownload
        self.versionResolver = versionResolver
    }

    /// Loads setname -> category pairs. Completion runs on the main actor.
    func loadCategories(completion: @escaping @MainActor ([String: String]) -> Void) {
        if let categoryCache {
            completion(categoryCache)
            return
        }
        let exe = executable
        let fs = fs
        let cacheDir = paths.cacheDirectory
        let allow = allowDownload
        let versionResolver = versionResolver
        Task.detached(priority: .userInitiated) {
            let result = await Self.loadCategories(
                executable: exe,
                cacheDirectory: cacheDir,
                fs: fs,
                allowDownload: allow,
                versionResolver: versionResolver
            )
            await MainActor.run {
                if let result, !result.isEmpty {
                    self.categoryCache = result
                }
                completion(result ?? [:])
            }
        }
    }

    /// Blocking; call off the main actor. The cache is keyed on the MAME
    /// version (same stamp as the machine cache); when the version cannot
    /// be determined the cache is skipped in both directions rather than
    /// shared under a placeholder key.
    nonisolated static func loadCategories(
        executable: String,
        cacheDirectory: URL,
        fs: FileSystem,
        allowDownload: Bool,
        session: URLSession = .shared,
        versionResolver: MAMEVersionResolver = MAMEVersionResolver()
    ) async -> [String: String]? {
        let cacheURL = versionResolver.version(executable: executable).map {
            cacheDirectory.appendingPathComponent("catver-\($0).json")
        }
        if let cacheURL,
           let cached = try? fs.readData(from: cacheURL),
           let dict = try? JSONDecoder().decode([String: String].self, from: cached),
           !dict.isEmpty {
            return dict
        }

        var text: String?
        // Local copy next to the MAME binary wins over a network download.
        let localURL = URL(fileURLWithPath: executable)
            .deletingLastPathComponent()
            .appendingPathComponent("catver.ini")
        if fs.fileExists(atPath: localURL.path),
           let data = try? fs.readData(from: localURL) {
            text = String(data: data, encoding: .utf8)
        }
        if text == nil, allowDownload, let sourceURL,
           let data = await download(sourceURL, session: session) {
            text = String(data: data, encoding: .utf8)
        }
        guard let text else {
            NSLog("MAMECatverStore: no catver.ini found locally and download not allowed; arcade genres stay \"Other\"")
            return nil
        }

        let categories = parseCatver(text)
        guard !categories.isEmpty else {
            NSLog("MAMECatverStore: parsed no categories from catver.ini")
            return nil
        }
        if let cacheURL, let data = try? JSONEncoder().encode(categories) {
            try? fs.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
            try? fs.writeData(data, to: cacheURL, options: .atomic)
        }
        return categories
    }

    /// Parses catver.ini: `setname=Category / Subcategory` lines under the
    /// `[Category]` section; `;` starts a comment. The reference file ships
    /// with classic Mac (`\r`) line endings, so split on any newline
    /// character rather than `\n`.
    nonisolated static func parseCatver(_ text: String) -> [String: String] {
        var categories: [String: String] = [:]
        var inCategorySection = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inCategorySection = line == "[Category]"
                continue
            }
            guard inCategorySection, !line.isEmpty, !line.hasPrefix(";") else { continue }
            guard let equals = line.firstIndex(of: "=") else { continue }
            let name = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
            let category = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !category.isEmpty else { continue }
            categories[name] = category
        }
        return categories
    }

    private nonisolated static func download(_ url: URL, session: URLSession) async -> Data? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                NSLog("MAMECatverStore: download failed for %@: HTTP %@", url.absoluteString,
                      (response as? HTTPURLResponse).map { String($0.statusCode) } ?? "non-HTTP response")
                return nil
            }
            return data
        } catch {
            NSLog("MAMECatverStore: download failed for %@: %@", url.absoluteString, error.localizedDescription)
            return nil
        }
    }
}
