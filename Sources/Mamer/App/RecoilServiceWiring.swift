import Foundation

/// Attaches the app's callbacks to a recoil service. Both are required so a
/// rebuilt service can never come up with one of them missing.
enum RecoilServiceWiring {
    static func attach(
        to service: RecoilService,
        onStatus: @escaping (String) -> Void,
        onSessionChanged: @escaping (Bool) -> Void
    ) {
        service.onStatus = onStatus
        service.onSessionChanged = onSessionChanged
    }
}
