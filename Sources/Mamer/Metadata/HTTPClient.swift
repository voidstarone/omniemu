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

struct URLSessionHTTPClientImpl: HTTPClient {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    func get(_ url: URL) async -> HTTPResponse {
        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                return .status(http.statusCode)
            }
            return .ok(data)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
