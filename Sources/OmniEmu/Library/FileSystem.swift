import FileAccess

// The disk's protocols, as the app's own names for them. The real disk,
// `FileSystemImpl`, is left out on purpose: only a composition root creates
// it, and imports `FileAccess` for that.
typealias FileReading = FileAccess.FileReading
typealias FileWriting = FileAccess.FileWriting
typealias FileSystem = FileAccess.FileSystem
typealias FileDescription = FileAccess.FileDescription
typealias FileDescribing = FileAccess.FileDescribing
typealias FileRelocating = FileAccess.FileRelocating
typealias FileTrashing = FileAccess.FileTrashing
typealias FileTransferring = FileAccess.FileTransferring
typealias FilePartReading = FileAccess.FilePartReading
typealias SymbolicLinking = FileAccess.SymbolicLinking
typealias TemporaryDirectoryProviding = FileAccess.TemporaryDirectoryProviding
typealias MountedVolume = FileAccess.MountedVolume
typealias VolumeListing = FileAccess.VolumeListing
typealias UserFolderLocating = FileAccess.UserFolderLocating
typealias HostFileSystem = FileAccess.HostFileSystem
