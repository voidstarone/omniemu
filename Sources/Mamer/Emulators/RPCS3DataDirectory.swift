import Foundation

/// Where RPCS3 keeps its virtual PS3 hard disk and its log. On macOS that
/// is ~/Library/Application Support/rpcs3 and ~/Library/Caches/rpcs3;
/// tests point both at temporary folders.
struct RPCS3DataDirectory: Sendable, Equatable {
    /// RPCS3's default (and, without a custom setup, only) user.
    static let defaultUserID = "00000001"

    let root: URL
    let logFile: URL

    init(root: URL, logFile: URL) {
        self.root = root
        self.logFile = logFile
    }

    /// The standard macOS locations under `home`.
    static func macOSDefault(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> RPCS3DataDirectory {
        let library = home.appendingPathComponent("Library", isDirectory: true)
        return RPCS3DataDirectory(
            root: library.appendingPathComponent("Application Support/rpcs3", isDirectory: true),
            logFile: library.appendingPathComponent("Caches/rpcs3/RPCS3.log")
        )
    }

    /// dev_hdd0/game: installed games, their updates and add-on data, one
    /// folder per title ID.
    var installedGamesDirectory: URL {
        root.appendingPathComponent("dev_hdd0/game", isDirectory: true)
    }

    /// dev_hdd0/home/<user>/exdata: the user's .rap licences.
    func licenceDirectory(userID: String = defaultUserID) -> URL {
        root.appendingPathComponent("dev_hdd0/home/\(userID)/exdata", isDirectory: true)
    }
}
