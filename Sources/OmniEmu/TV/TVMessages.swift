import Foundation

/// What the TV app asks over HTTP.
struct TVRequest: Equatable, Sendable {
    /// Larger than any the TV app makes.
    static let sizeLimit = 8 << 10
    static let keyHeader = "x-omniemu-key"

    let method: String
    let path: [String]
    let query: [String: String]
    /// The TV's secret, which tells it from everything else on the network.
    let key: String?
    /// The TV's IPv4 address.
    let sender: String

    /// Nil while the head is not complete, or when it is not HTTP.
    init?(head: Data, sender: String) {
        guard let end = head.range(of: Data("\r\n\r\n".utf8)),
              let text = String(data: head[..<end.lowerBound], encoding: .utf8) else { return nil }
        var lines = text.components(separatedBy: "\r\n")[...]
        let parts = lines.removeFirst().split(separator: " ")
        guard parts.count == 3, let url = URLComponents(string: String(parts[1])) else { return nil }
        method = String(parts[0])
        path = url.path.split(separator: "/").map(String.init)
        query = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
        key = lines.lazy.compactMap { line -> String? in
            guard let colon = line.firstIndex(of: ":"), line[..<colon].lowercased() == Self.keyHeader else { return nil }
            return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }.first
        self.sender = sender
    }
}

struct TVResponse: Equatable, Sendable {
    enum Status: Int, Sendable {
        case ok = 200, badRequest = 400, needsApproval = 401, refused = 403, notFound = 404
    }

    let status: Status
    var type = "text/plain; charset=utf-8"
    var body = Data()

    static func lines(_ lines: [[String]]) -> TVResponse {
        TVResponse(status: .ok, body: Data(TVLines.text(lines).utf8))
    }

    /// As it goes over the wire.
    var data: Data {
        Data("""
        HTTP/1.1 \(status.rawValue) \(status)\r
        Content-Type: \(type)\r
        Content-Length: \(body.count)\r
        Connection: close\r
        \r

        """.utf8) + body
    }
}

/// Text the TV app reads without a JSON parser: a line per item, with tabs
/// between its fields.
enum TVLines {
    static func text(_ lines: [[String]]) -> String {
        lines.map { $0.map(field).joined(separator: "\t") + "\n" }.joined()
    }

    private static func field(_ text: String) -> String {
        text.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
    }
}
