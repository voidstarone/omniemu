import Foundation

/// Where Mamer's own web service lives (mamer.ratbum.com) and the key the
/// app sends it. Read from Info.plist (`MamerServiceURL`,
/// `MamerServiceKey`) so a build can point at another deployment. The key
/// ships inside the app: it keeps casual callers out, it is not a secret.
struct MamerService: Equatable, Sendable {
    let baseURL: URL
    let appKey: String

    /// Nil when the bundle does not name a service.
    static func fromBundle(_ bundle: Bundle = .main) -> MamerService? {
        from(infoDictionary: bundle.infoDictionary ?? [:])
    }

    static func from(infoDictionary info: [String: Any]) -> MamerService? {
        guard let text = (info["MamerServiceURL"] as? String)?.trimmingCharacters(in: .whitespaces),
              !text.isEmpty, let url = URL(string: text), url.scheme == "https" else { return nil }
        let key = (info["MamerServiceKey"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return MamerService(baseURL: url, appKey: key)
    }
}
