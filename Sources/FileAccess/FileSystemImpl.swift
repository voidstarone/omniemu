import Foundation

/// The real disk, and the only code that talks to `FileManager`.
public struct FileSystemImpl: HostFileSystem {
    private var manager: FileManager { .default }
    private static let transferChunk = 4 << 20

    public init() {}

    // MARK: - FileSystem

    public func fileExists(atPath path: String, isDirectory: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        manager.fileExists(atPath: path, isDirectory: isDirectory)
    }

    public func isExecutableFile(atPath path: String) -> Bool {
        manager.isExecutableFile(atPath: path)
    }

    public func contentsOfDirectory(at url: URL, includingPropertiesForKeys keys: [URLResourceKey]?, options: FileManager.DirectoryEnumerationOptions) throws -> [URL] {
        // Foundation asks for the Finder flags of every single file to skip
        // the hidden ones: 60 ms each on a network share, 3 s for 50 games.
        // The names tell the ones that matter (".DS_Store", "._Game.iso").
        let entries = try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: options.subtracting(.skipsHiddenFiles))
        guard options.contains(.skipsHiddenFiles) else { return entries }
        return entries.filter { !$0.lastPathComponent.hasPrefix(".") }
    }

    public func readData(from url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    public func createDirectory(at url: URL, withIntermediateDirectories createIntermediates: Bool) throws {
        try manager.createDirectory(at: url, withIntermediateDirectories: createIntermediates)
    }

    public func removeItem(at url: URL) throws {
        try manager.removeItem(at: url)
    }

    public func writeData(_ data: Data, to url: URL, options: Data.WritingOptions) throws {
        try data.write(to: url, options: options)
    }

    // MARK: - FileDescribing

    /// From the path: a URL caches what it was once asked.
    public func describe(_ url: URL) throws -> FileDescription {
        let attributes = try manager.attributesOfItem(atPath: url.path)
        let type = attributes[.type] as? FileAttributeType
        return FileDescription(
            url: url,
            isDirectory: type == .typeDirectory,
            isRegularFile: type == .typeRegular,
            size: type == .typeDirectory ? 0 : (attributes[.size] as? NSNumber)?.int64Value ?? 0,
            modified: attributes[.modificationDate] as? Date ?? .distantPast
        )
    }

    public func describeContents(of directory: URL) throws -> [FileDescription] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        return try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)).map { url in
            let values = try url.resourceValues(forKeys: keys)
            return FileDescription(
                url: url,
                isDirectory: values.isDirectory == true,
                isRegularFile: values.isRegularFile == true,
                size: Int64(values.fileSize ?? 0),
                modified: values.contentModificationDate ?? .distantPast
            )
        }
    }

    // MARK: - FileRelocating

    public func moveItem(at source: URL, to destination: URL) throws {
        try manager.moveItem(at: source, to: destination)
    }

    public func copyItem(at source: URL, to destination: URL) throws {
        try manager.copyItem(at: source, to: destination)
    }

    public func replaceItem(at url: URL, with replacement: URL) throws {
        _ = try manager.replaceItemAt(url, withItemAt: replacement)
    }

    public func renameFile(at source: URL, over destination: URL) throws {
        guard rename(source.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    // MARK: - FileTrashing

    public func hasTrash(for url: URL) -> Bool {
        (try? manager.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: false)) != nil
    }

    public func trashItem(at url: URL) throws {
        try manager.trashItem(at: url, resultingItemURL: nil)
    }

    // MARK: - FileTransferring

    public func copyContents(of source: URL, to destination: URL, advanced: (Int) -> Void) throws {
        guard manager.createFile(atPath: destination.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        while try autoreleasepool(invoking: {
            try Task.checkCancellation()
            guard let data = try input.read(upToCount: Self.transferChunk), !data.isEmpty else { return false }
            try output.write(contentsOf: data)
            advanced(data.count)
            return true
        }) {}
    }

    // MARK: - FilePartReading

    public func readPart(of url: URL, at offset: UInt64, count: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        return try handle.read(upToCount: count) ?? Data()
    }

    public func setModificationDate(_ date: Date, of url: URL) throws {
        try manager.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    // MARK: - SymbolicLinking

    public func resolvingSymbolicLinks(in url: URL) -> URL { url.resolvingSymlinksInPath() }

    public func createSymbolicLink(at url: URL, withDestinationURL destinationURL: URL) throws {
        try manager.createSymbolicLink(at: url, withDestinationURL: destinationURL)
    }

    // MARK: - Places

    public var temporaryDirectory: URL { manager.temporaryDirectory }
    public var homeDirectory: URL { manager.homeDirectoryForCurrentUser }
    public var applicationSupportDirectory: URL { manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    public var cachesDirectory: URL { manager.urls(for: .cachesDirectory, in: .userDomainMask)[0] }

    public func mountedVolumeRoots() -> Set<String> { roots { _ in true } }

    public func mountedNetworkRoots() -> Set<String> { roots { $0.f_flags & UInt32(MNT_LOCAL) == 0 } }

    private func roots(where isWanted: (statfs) -> Bool) -> Set<String> {
        // From the kernel's list: `mountedVolumeURLs` asks every volume, and
        // a network share that stopped answering never replies.
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return [] }
        defer { free(list) }
        return Set(UnsafeBufferPointer(start: list, count: Int(count)).compactMap { volume in
            guard volume.f_flags & UInt32(MNT_DONTBROWSE) == 0, isWanted(volume) else { return nil }
            return withUnsafeBytes(of: volume.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        })
    }

    public func mountedVolumes() -> [MountedVolume] {
        volumeURLs(including: [.volumeUUIDStringKey]).map { url in
            let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey])
            return MountedVolume(rootPath: url.path, uuid: values?.volumeUUIDString)
        }
    }

    private func volumeURLs(including keys: [URLResourceKey]?) -> [URL] {
        manager.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
    }
}
