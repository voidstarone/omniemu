import Foundation

/// What the Platforms tab's Scan Games button can do for one platform.
enum PlatformScanState: Equatable {
    case ready(gameCount: Int)
    case scanning
    /// No emulator runs the platform.
    case noEmulator

    var canScan: Bool {
        if case .ready = self { true } else { false }
    }

    /// The line beside the button.
    var text: String {
        switch self {
        case .ready(let count): String(localized: "\(count) games")
        case .scanning: String(localized: "Scanning…")
        case .noEmulator: String(localized: "No emulator set up")
        }
    }
}

/// Scans one platform's games on request.
@MainActor
protocol PlatformScanning: AnyObject {
    func state(of consoleKey: String) -> PlatformScanState
    func scan(consoleKey: String)
    /// Runs `handler` whenever a scan starts or ends.
    func observeScans(_ handler: @escaping () -> Void)
}

@MainActor
final class PlatformScannerImpl: PlatformScanning {
    private let library: GameLibrary

    init(library: GameLibrary) {
        self.library = library
    }

    func state(of consoleKey: String) -> PlatformScanState {
        if library.isScanning { return .scanning }
        guard library.canScan(consoleKey: consoleKey) else { return .noEmulator }
        return .ready(gameCount: library.entries.count { $0.consoleKey == consoleKey && !$0.isBios })
    }

    func scan(consoleKey: String) {
        library.scan(consoleKey: consoleKey)
    }

    func observeScans(_ handler: @escaping () -> Void) {
        library.addObserver(handler)
    }
}
