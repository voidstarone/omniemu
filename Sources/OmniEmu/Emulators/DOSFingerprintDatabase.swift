import Foundation

/// The Total DOS Collection's file listing as a `DOSFingerprintIndex`,
/// kept in the cache directory. Like `DOSGameDatabase`, scans read the
/// cached copy only; `refresh` downloads a new one for the next scan.
protocol DOSFingerprintDatabase: Sendable {
    /// The cached index, or nil before it was ever built.
    func cachedIndex() async -> DOSFingerprintIndex?
    /// The index, downloading and building it when missing or stale.
    func index() async -> DOSFingerprintIndex?
}

extension DOSFingerprintDatabase {
    func refresh() async {
        _ = await index()
    }
}

/// Downloads tdc_daily.zip (about 55 MB; its dat is 330 MB), streams the
/// dat into a ten-megabyte index and drops both. The collection publishes
/// the dat for its DOSCenter tool; libretro builds its DOS.dat from it.
///
/// The site serves plain HTTP only, so the download needs an App
/// Transport Security exception for totaldoscollection.org; without one
/// it fails and matching runs on libretro's dat alone.
struct DOSFingerprintDatabaseImpl: DOSFingerprintDatabase {
    static let url = URL(string: "http://www.totaldoscollection.org/nugnugnug/tdc_daily.zip")!
    static let member = "tdc_daily.dat"
    /// The dat changes daily, a game's files hardly ever.
    static let maxAge: TimeInterval = 30 * 24 * 3600

    private let downloaded: DownloadedIndex<DOSFingerprintIndex>

    init(
        cacheDirectory: URL,
        downloader: FileDownloading,
        extractor: ZipExtracting,
        fs: FileSystem & FilePartReading,
        now: @escaping @Sendable () -> Date
    ) {
        let download = ZippedDatabaseDownload(
            url: Self.url,
            member: Self.member,
            files: fs,
            downloader: downloader,
            extractor: extractor,
            scratchDirectory: cacheDirectory.appendingPathComponent("downloads", isDirectory: true)
        )
        downloaded = DownloadedIndex(
            label: "Total DOS Collection",
            // Versioned: bump when the index's shape or its builder's
            // rules change.
            cacheFile: cacheDirectory.appendingPathComponent("tdc-fingerprints.v1.plist"),
            maxAge: Self.maxAge,
            format: .binaryPropertyList,
            fs: fs,
            now: now,
            build: {
                try await download.withExtractedFile { file in
                    NSLog("DOSBox Staging: indexing the Total DOS Collection dat")
                    let index = try Self.build(from: file, on: fs)
                    guard !index.isEmpty else { throw DownloadedIndexError.parse("\(Self.member) lists no games") }
                    return index
                }
            }
        )
    }

    func cachedIndex() async -> DOSFingerprintIndex? {
        await downloaded.cachedIndex()
    }

    func index() async -> DOSFingerprintIndex? {
        await downloaded.index()
    }

    static func build(from dat: URL, on disk: FilePartReading) throws -> DOSFingerprintIndex {
        var builder = DOSFingerprintIndexBuilder()
        try DOSCenterDatParser.parse(contentsOf: dat, on: disk) { builder.add($0, files: $1) }
        return builder.build()
    }
}
