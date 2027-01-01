import Foundation

/// Takes one file out of a zip archive.
protocol ZipExtracting: Sendable {
    /// Extracts `member` into `directory` and returns its path.
    func extract(member: String, from archive: URL, into directory: URL) async throws -> URL
}

/// Backed by the system's `/usr/bin/unzip`, which streams large members
/// (LaunchBox's is half a gigabyte) without holding them in memory.
struct UnzipExtractorImpl: ZipExtracting {
    private let runner: ProcessRunner

    init(runner: ProcessRunner) {
        self.runner = runner
    }

    func extract(member: String, from archive: URL, into directory: URL) async throws -> URL {
        let request = ProcessRequest(
            executable: "/usr/bin/unzip",
            arguments: ["-o", "-q", archive.path, member, "-d", directory.path],
            timeout: 10 * 60
        )
        let runner = runner
        // The runner blocks until unzip exits; keep that off the
        // concurrency pool's threads.
        let result: ProcessResult = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result { try runner.run(request) })
            }
        }
        guard result.succeeded else {
            throw DownloadedIndexError.extract("unzip exited with status \(result.terminationStatus) for \(member)")
        }
        return directory.appendingPathComponent(member)
    }
}

/// Downloads an archive into a scratch folder, extracts one member and
/// hands it to `parse`; the scratch folder is removed afterwards, whatever
/// happens. Shared by the sources that publish their database as a zip.
struct ZippedDatabaseDownload: Sendable {
    let url: URL
    let member: String
    let files: FileWriting
    let downloader: FileDownloading
    let extractor: ZipExtracting
    let scratchDirectory: URL

    func withExtractedFile<Value>(_ parse: (URL) async throws -> Value) async throws -> Value {
        let folder = scratchDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        let archive = folder.appendingPathComponent("download.zip")
        switch await downloader.download(url, to: archive) {
        case .ok:
            break
        case .status(let code):
            throw DownloadedIndexError.download("HTTP \(code) from \(url.host ?? url.absoluteString)")
        case .failed(let message):
            throw DownloadedIndexError.download(message)
        }
        let file = try await extractor.extract(member: member, from: archive, into: folder)
        return try await parse(file)
    }
}
