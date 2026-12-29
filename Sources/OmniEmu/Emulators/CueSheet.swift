import Foundation

/// CUE sheet handling shared by the disc-image providers: a cue is the
/// launch target, and the track files it references must not list as
/// separate games.
enum CueSheet {
    /// File names referenced by `FILE` lines, in order:
    /// `FILE "Game (Track 1).bin" BINARY` or unquoted `FILE game.bin BINARY`.
    nonisolated static func referencedFiles(in text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.uppercased().hasPrefix("FILE ") else { return nil }
            let rest = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if rest.hasPrefix("\"") {
                let body = rest.dropFirst()
                guard let close = body.firstIndex(of: "\"") else { return nil }
                return String(body[..<close])
            }
            return rest.split(separator: " ").first.map(String.init)
        }
    }

    /// Track files a cue references, resolved next to the cue. Unreadable
    /// cues yield an empty list.
    nonisolated static func trackURLs(of cue: URL, fs: FileSystem) -> [URL] {
        guard let data = try? fs.readData(from: cue),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        let folder = cue.deletingLastPathComponent()
        return referencedFiles(in: text).map { folder.appendingPathComponent($0) }
    }

    /// Drops every file a scanned cue references, plus same-named
    /// bin/img files beside a cue (covers cues that fail to parse). Cues
    /// and unrelated images are kept.
    nonisolated static func droppingTracks(_ media: [ScannedMedia], fs: FileSystem) -> [ScannedMedia] {
        let cues = media.filter { $0.url.pathExtension.lowercased() == "cue" }
        guard !cues.isEmpty else { return media }
        var shadowed = Set<String>()
        for cue in cues {
            for track in trackURLs(of: cue.url, fs: fs) {
                shadowed.insert(track.standardizedFileURL.path.lowercased())
            }
            let base = cue.url.deletingPathExtension()
            for ext in ["bin", "img"] {
                shadowed.insert(base.appendingPathExtension(ext).standardizedFileURL.path.lowercased())
            }
        }
        return media.filter { item in
            item.url.pathExtension.lowercased() == "cue"
                || !shadowed.contains(item.url.standardizedFileURL.path.lowercased())
        }
    }
}
