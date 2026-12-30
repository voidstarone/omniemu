import Foundation

/// Where OmniEmu's own web service lives (omniemu.voidstar.one) and the key the
/// app sends it. Read from Info.plist (`OmniEmuServiceURL`,
/// `OmniEmuServiceKey`) so a build can point at another deployment. The key
/// ships inside the app: it keeps casual callers out, it is not a secret.
struct OmniEmuService: Equatable, Sendable {
    let baseURL: URL
    let appKey: String

    /// Nil when the bundle does not name a service.
    static func fromBundle(_ bundle: Bundle) -> OmniEmuService? {
        from(infoDictionary: bundle.infoDictionary ?? [:])
    }

    static func from(infoDictionary info: [String: Any]) -> OmniEmuService? {
        guard let text = (info["OmniEmuServiceURL"] as? String)?.trimmingCharacters(in: .whitespaces),
              !text.isEmpty, let url = URL(string: text), url.scheme == "https" else { return nil }
        let key = (info["OmniEmuServiceKey"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        return OmniEmuService(baseURL: url, appKey: key)
    }
}
