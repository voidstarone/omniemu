import Foundation

/// Copies an unreadable/corrupt file aside (timestamped) before a fresh
/// copy replaces it, so user data stays recoverable. One implementation for
/// every persistence path instead of four near-identical copies.
enum CorruptFileQuarantine {
    /// `data` is the already-read contents when the caller has them;
    /// nil re-reads the file at `url`.
    static func quarantine(fileAt url: URL, data: Data?, fs: FileSystem, now: Date = Date()) {
        let stamp = ISO8601DateFormatter().string(from: now)
            .replacingOccurrences(of: ":", with: "-")
        let quarantineURL = url.appendingPathExtension("corrupt-\(stamp)")
        do {
            let contents: Data
            if let data {
                contents = data
            } else {
                contents = try fs.readData(from: url)
            }
            try fs.writeData(contents, to: quarantineURL, options: .atomic)
            try fs.removeItem(at: url)
            NSLog("Quarantined unreadable file at %@", quarantineURL.path)
        } catch {
            NSLog("Quarantine failed for %@: %@", url.path, error.localizedDescription)
        }
    }
}
