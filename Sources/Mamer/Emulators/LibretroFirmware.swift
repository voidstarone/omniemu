import CryptoKit
import Foundation

/// A BIOS file as its core looks for it, known by its contents because
/// collections name the same dump many ways.
struct LibretroFirmware: Equatable, Sendable {
    let fileName: String
    let md5: String
    /// In bytes. Only files this large are read, which spares hashing games.
    var size = 512 * 1024
}

/// The BIOS files in the player's system folder. Mamer ships and downloads
/// none: it copies the user's own.
protocol LibretroFirmwareStore: Sendable {
    func isReady(_ system: LibretroSystem) -> Bool
    /// Copies the files `system` still lacks from the media directories, or
    /// from a "bios" folder in or beside one. Blocks on disk I/O.
    func collect(for system: LibretroSystem, near directories: [URL])
}

struct LibretroFirmwareStoreImpl: LibretroFirmwareStore {
    let directory: URL

    func isReady(_ system: LibretroSystem) -> Bool {
        system.firmware.isEmpty || system.firmware.contains(where: isInstalled)
    }

    func collect(for system: LibretroSystem, near directories: [URL]) {
        var missing = system.firmware.filter { !isInstalled($0) }
        var searched: Set<URL> = []
        for folder in directories.flatMap(Self.searchFolders) where !missing.isEmpty && searched.insert(folder).inserted {
            for file in Self.candidates(in: folder, sizes: Set(missing.map(\.size))) {
                guard let contents = try? Data(contentsOf: file) else { continue }
                let md5 = Insecure.MD5.hash(data: contents).map { String(format: "%02x", $0) }.joined()
                guard let match = missing.first(where: { $0.md5 == md5 }) else { continue }
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try contents.write(to: url(of: match), options: .atomic)
                    // Another version may go by the same file name.
                    missing.removeAll { $0.fileName == match.fileName }
                } catch {
                    NSLog("Mamer: cannot copy the BIOS %@: %@", file.path, error.localizedDescription)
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

    private static func candidates(in folder: URL, sizes: Set<Int>) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files ?? []).filter { file in
            (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(sizes.contains) ?? false
        }
    }

    private func isInstalled(_ firmware: LibretroFirmware) -> Bool {
        FileManager.default.fileExists(atPath: url(of: firmware).path)
    }

    private func url(of firmware: LibretroFirmware) -> URL {
        directory.appendingPathComponent(firmware.fileName)
    }
}
