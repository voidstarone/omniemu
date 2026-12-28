import Foundation

enum HTTPResponse: Equatable, Sendable {
    /// HTTP 200 with its body.
    case ok(Data)
    /// Any other HTTP status.
    case status(Int)
    /// No response at all (offline, timeout, ...).
    case failed(String)
}

/// The one network operation the metadata agents need, behind a protocol
/// so fetchers and agents are tested without the network.
protocol HTTPClient: Sendable {
    func get(_ url: URL) async -> HTTPResponse
}

/// Sends a request that is more than a plain GET: a POST with a body and
/// headers, for APIs that take their query in the body (IGDB) or hand out
/// tokens (Twitch).
protocol HTTPRequestSending: Sendable {
    func send(_ request: URLRequest) async -> HTTPResponse
}

/// Downloads a file too large to hold in memory (a metadata archive)
/// straight to disk.
protocol FileDownloading: Sendable {
    /// Moves the downloaded body to `destination`, replacing any file
    /// there. `.ok` carries no data: the body is the file.
    func download(_ url: URL, to destination: URL) async -> HTTPResponse
}

struct URLSessionHTTPClientImpl: HTTPClient, HTTPRequestSending, FileDownloading {
    private let files: FileSystem & FileRelocating
    private let session: URLSession
    private let downloadSession: URLSession

    init(files: FileSystem & FileRelocating) {
        self.files = files
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)

        // Archives run to a hundred megabytes: the request timeout guards
        // a stalled connection, the resource timeout the whole transfer.
        let downloads = URLSessionConfiguration.default
        downloads.timeoutIntervalForRequest = 60
        downloads.timeoutIntervalForResource = 30 * 60
        downloads.waitsForConnectivity = false
        downloadSession = URLSession(configuration: downloads)
    }

    func get(_ url: URL) async -> HTTPResponse {
        await send(URLRequest(url: url))
    }

    func send(_ request: URLRequest) async -> HTTPResponse {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .status(http.statusCode)
            }
            return .ok(data)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    func download(_ url: URL, to destination: URL) async -> HTTPResponse {
        do {
            let (temporary, response) = try await downloadSession.download(from: url)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                try? files.removeItem(at: temporary)
                return .status(http.statusCode)
            }
            try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            if files.fileExists(atPath: destination.path) {
                try files.removeItem(at: destination)
            }
            try files.moveItem(at: temporary, to: destination)
            return .ok(Data())
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
