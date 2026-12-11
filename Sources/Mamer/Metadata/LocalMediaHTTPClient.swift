import Foundation

/// A URL naming one file inside a disc image, so artwork agents can point
/// at it the way they point at a web image:
/// `mamer-disc:///Volumes/games/Wet.iso?file=PS3_GAME/ICON0.PNG`.
enum DiscFileURL {
    static let scheme = "mamer-disc"

    static func make(image: URL, file: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = ""
        components.path = image.path
        components.queryItems = [URLQueryItem(name: "file", value: file)]
        return components.url
    }

    /// The image and the file path inside it, or nil for any other URL.
    static func parse(_ url: URL) -> (image: URL, file: String)? {
        guard url.scheme == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let file = components.queryItems?.first(where: { $0.name == "file" })?.value,
              !components.path.isEmpty
        else { return nil }
        return (URL(fileURLWithPath: components.path), file)
    }
}

/// Answers `file:` URLs and disc-file URLs from local media, and passes
/// every other URL to `remote`, so the fetchers treat a game's own files
/// like any other artwork source. A missing file answers 404, the same
/// permanent "no image" a web host gives.
struct LocalMediaHTTPClient: HTTPClient {
    /// Disc art is a few megabytes at most (a PS3 PIC1 is 1920x1080).
    static let maxDiscFileSize = 16 * 1024 * 1024

    private let remote: HTTPClient
    private let fs: FileSystem
    private let discFiles: DiscFileReading

    init(
        remote: HTTPClient = URLSessionHTTPClientImpl(),
        fs: FileSystem = DefaultFileSystem(),
        discFiles: DiscFileReading = ISO9660FileReaderImpl()
    ) {
        self.remote = remote
        self.fs = fs
        self.discFiles = discFiles
    }

    func get(_ url: URL) async -> HTTPResponse {
        if url.isFileURL {
            return Self.response((try? fs.readData(from: url)))
        }
        if let (image, file) = DiscFileURL.parse(url) {
            return Self.response(discFiles.contents(ofFile: file, inImage: image, maxBytes: Self.maxDiscFileSize))
        }
        return await remote.get(url)
    }

    private static func response(_ data: Data?) -> HTTPResponse {
        data.map(HTTPResponse.ok) ?? .status(404)
    }
}
