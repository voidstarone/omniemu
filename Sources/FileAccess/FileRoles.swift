import Foundation

/// A file or folder as it is on disk. A link is neither.
public struct FileDescription: Equatable, Sendable {
    public let url: URL
    public let isDirectory: Bool
    public let isRegularFile: Bool
    /// In bytes; 0 for what is not a file.
    public let size: Int64
    public let modified: Date

    public init(url: URL, isDirectory: Bool, isRegularFile: Bool, size: Int64, modified: Date) {
        self.url = url
        self.isDirectory = isDirectory
        self.isRegularFile = isRegularFile
        self.size = size
        self.modified = modified
    }
}

public protocol FileDescribing: Sendable {
    /// Read anew on every call.
    func describe(_ url: URL) throws -> FileDescription
    /// Everything directly in a folder, hidden files included. Cheaper on
    /// network drives than describing each file.
    func describeContents(of directory: URL) throws -> [FileDescription]
}

/// Puts whole files and folders elsewhere.
public protocol FileRelocating: Sendable {
    /// Fails when something is at `destination` already.
    func moveItem(at source: URL, to destination: URL) throws
    /// Fails when something is at `destination` already.
    func copyItem(at source: URL, to destination: URL) throws
    /// Puts `replacement` in the place of the file or folder at `url`.
    func replaceItem(at url: URL, with replacement: URL) throws
    /// Moves a file on its own volume in one step, over any file at
    /// `destination`.
    func renameFile(at source: URL, over destination: URL) throws
}

/// Moves files and folders to the Trash. Many network drives have none.
public protocol FileTrashing: Sendable {
    /// Whether the volume `url` is on has a Trash.
    func hasTrash(for url: URL) -> Bool
    func trashItem(at url: URL) throws
}

/// Copies one large file piece by piece.
public protocol FileTransferring: Sendable {
    /// Writes what `source` holds to `destination`; `advanced` is told the
    /// size of each piece. Stops when the current task is cancelled, leaving
    /// the pieces so far.
    func copyContents(of source: URL, to destination: URL, advanced: (Int) -> Void) throws
    func setModificationDate(_ date: Date, of url: URL) throws
}

/// Reads a piece of a file, so that telling what a large one is does not
/// take reading it whole.
public protocol FilePartReading: Sendable {
    /// Fewer bytes than `count` where the file ends.
    func readPart(of url: URL, at offset: UInt64, count: Int) throws -> Data
}

public protocol SymbolicLinking: Sendable {
    func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws
    /// Where `url` really is, with every link on the way followed.
    func resolvingSymbolicLinks(in url: URL) -> URL
}

/// Where files that need not last go.
public protocol TemporaryDirectoryProviding: Sendable {
    var temporaryDirectory: URL { get }
}

public struct MountedVolume: Equatable, Sendable {
    public let rootPath: String
    public let uuid: String?

    public init(rootPath: String, uuid: String?) {
        self.rootPath = rootPath
        self.uuid = uuid
    }
}

/// The volumes connected right now, hidden ones left out.
public protocol VolumeListing: Sendable {
    func mountedVolumeRoots() -> Set<String>
    /// Those of them that are network shares.
    func mountedNetworkRoots() -> Set<String>
    func mountedVolumes() -> [MountedVolume]
}

/// The current user's folders.
public protocol UserFolderLocating: Sendable {
    var homeDirectory: URL { get }
    var applicationSupportDirectory: URL { get }
    var cachesDirectory: URL { get }
}

/// Everything at once, for composition roots to hand out in parts.
public typealias HostFileSystem = FileSystem & FileDescribing & FileRelocating & FileTrashing & FileTransferring & FilePartReading
    & SymbolicLinking & TemporaryDirectoryProviding & VolumeListing & UserFolderLocating
