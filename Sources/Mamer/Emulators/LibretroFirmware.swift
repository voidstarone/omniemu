import CryptoKit
import Foundation

/// A BIOS file as its core looks for it, known by its contents because
/// collections name the same dump many ways.
struct LibretroFirmware: Equatable, Sendable {
    let fileName: String
    let md5: String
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
    /// Every BIOS the player uses is this large, which spares hashing games.
    private static let size = 512 * 1024

    let directory: URL

    func isReady(_ system: LibretroSystem) -> Bool {
        system.firmware.isEmpty || system.firmware.contains(where: isInstalled)
    }

    func collect(for system: LibretroSystem, near directories: [URL]) {
        var missing = system.firmware.filter { !isInstalled($0) }
        var searched: Set<URL> = []
        for folder in directories.flatMap(Self.searchFolders) where !missing.isEmpty && searched.insert(folder).inserted {
            for file in Self.candidates(in: folder) {
                guard let contents = try? Data(contentsOf: file) else { continue }
                let md5 = Insecure.MD5.hash(data: contents).map { String(format: "%02x", $0) }.joined()
                guard let match = missing.firstIndex(where: { $0.md5 == md5 }) else { continue }
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try contents.write(to: url(of: missing[match]), options: .atomic)
                    missing.remove(at: match)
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

    private static func candidates(in folder: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return (files ?? []).filter { (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) == size }
    }

    private func isInstalled(_ firmware: LibretroFirmware) -> Bool {
        FileManager.default.fileExists(atPath: url(of: firmware).path)
    }

    private func url(of firmware: LibretroFirmware) -> URL {
        directory.appendingPathComponent(firmware.fileName)
    }
}
