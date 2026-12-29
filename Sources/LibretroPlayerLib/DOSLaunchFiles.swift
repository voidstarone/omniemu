import FileAccess
import Foundation
import GameContents

/// A playlist for DOSBox Pure that lays a small folder over the game, with a
/// note in it that names the program to start. The core puts what the game
/// writes in an archive named as the playlist, so the game stays as it is.
struct DOSLaunchFilesImpl: LaunchFileMaking {
    private static let overlay = "#EXT-DOSBOX-PURE-OVERLAY"
    /// Where the core looks for the program to start.
    private static let startNote = "AUTOBOOT.DBP"

    let disk: FileSystem & FileDescribing
    let archives: ZipDirectoryReading

    func write(for game: URL, saves: URL, to folder: URL) throws -> URL {
        // Fails here, with the system's reason, when it is missing.
        let isFolder = try disk.describe(game).isDirectory
        let name = isFolder ? game.lastPathComponent : game.deletingPathExtension().lastPathComponent
        let changes = saves.appendingPathComponent("\(name).pure.zip", isDirectory: false)
        var layers = [game]
        // Without a program the core shows what there is to choose from.
        if let program = program(of: game, isFolder: isFolder, changes: changes, named: name) {
            let start = folder.appendingPathComponent("start", isDirectory: true)
            try disk.createDirectory(at: start, withIntermediateDirectories: true)
            let path = "C:\\" + program.joined(separator: "\\") + "\r\n"
            try disk.writeData(
                Data(path.utf8), to: start.appendingPathComponent(Self.startNote, isDirectory: false), options: []
            )
            layers.append(start)
        }
        let playlist = folder.appendingPathComponent("\(name).m3u", isDirectory: false)
        let lines = layers.flatMap { [Self.overlay, $0.path] }
        try disk.writeData(Data((lines.joined(separator: "\n") + "\n").utf8), to: playlist, options: [])
        return playlist
    }

    private func program(of game: URL, isFolder: Bool, changes: URL, named name: String) -> [String]? {
        let own = isFolder
            ? DOSGameTree.listing(of: game, fs: disk)
            : DOSGameTree.listing(paths: archives.members(ofArchive: game)?.map(\.path) ?? [])
        // Installers put the game among the changes, and then it is that one
        // to start.
        let installed = archives.members(ofArchive: changes)?.map(\.path) ?? []
        let both = DOSGameTree.listing(paths: Self.onDrive(own) + installed)
        for listing in installed.isEmpty ? [own] : [both, own] {
            switch DOSProgramPicker.plan(for: listing, gameName: name).program {
            case .run(let path), .install(let path): return path.allSatisfy(Self.isDOSName) ? path : nil
            case .prompt: continue
            }
        }
        return nil
    }

    /// The files by their place on the drive.
    private static func onDrive(_ listing: DOSGameListing) -> [[String]] { listing.files.map { listing.root + $0 } }

    /// The core shortens other names in its own way, so nobody knows them here.
    private static func isDOSName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard let base = parts.first, (1...8).contains(base.count), parts.count <= 2, parts.count == 1 || parts[1].count <= 3
        else { return false }
        return name.allSatisfy { $0.isASCII && !$0.isWhitespace }
    }
}
