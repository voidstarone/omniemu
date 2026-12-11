import Foundation

/// Runs blocking filesystem work (directory walks, disc header reads) off
/// the main actor and hands the result back on it. Media directories often
/// live on network shares where a single listing takes seconds; doing that
/// on the main actor freezes the UI and starves the library's scan timeout.
enum BackgroundDiskWork {
    static func run<Result: Sendable>(
        _ work: @escaping @Sendable () -> Result,
        then deliver: @escaping @MainActor (Result) -> Void
    ) {
        Task.detached(priority: .userInitiated) {
            let result = work()
            await deliver(result)
        }
    }
}
