import AppKit

/// What the user is told and asked about a volume a game needs.
@MainActor
protocol MissingVolumeAlerting: AnyObject {
    /// True when the user wants the share connected.
    func offersToConnect(_ volume: MissingVolume, toPlay title: String) async -> Bool
    func tell(_ message: String, details: String) async
}

/// Connects the share a game is on, if the user likes, and plays the game.
@MainActor
final class MissingVolumeFlow {
    private let alerts: MissingVolumeAlerting
    private let connector: ShareConnecting
    private let volumes: GameVolumeChecking
    /// Games of the share were greyed out without it.
    private let volumeConnected: @MainActor () -> Void
    private var running: Task<Void, Never>?

    init(
        alerts: MissingVolumeAlerting, connector: ShareConnecting, volumes: GameVolumeChecking,
        volumeConnected: @escaping @MainActor () -> Void
    ) {
        self.alerts = alerts
        self.connector = connector
        self.volumes = volumes
        self.volumeConnected = volumeConnected
    }

    /// Returns at once. One at a time: further games are ignored while the
    /// user is asked or the server is waited for.
    func handle(_ launch: BlockedLaunch) {
        guard running == nil else { return }
        running = Task {
            await run(launch)
            running = nil
        }
    }

    private func run(_ launch: BlockedLaunch) async {
        let volume = launch.volume
        guard let share = volume.shareURL else {
            return await alerts.tell(
                MissingVolumeText.title, details: MissingVolumeText.connectByHand(volume, title: launch.game.displayTitle)
            )
        }
        guard await alerts.offersToConnect(volume, toPlay: launch.game.displayTitle) else { return }
        do {
            try await connector.connect(to: share)
        } catch is CancellationError {
            return
        } catch {
            NSLog("OmniEmu: connecting to volume %@ failed: %@", volume.name, "\(error)")
            return await alerts.tell(MissingVolumeText.failed(volume), details: error.localizedDescription)
        }
        guard await volumes.missingVolume(of: launch.game.mediaURL) == nil else {
            return await alerts.tell(MissingVolumeText.title, details: MissingVolumeText.elsewhere(volume))
        }
        launch.retry()
        volumeConnected()
    }
}

enum MissingVolumeText {
    static var title: String { String(localized: "Game volume not connected") }

    /// One line, for the cabinet's marquee and the TV.
    static func short(_ volume: MissingVolume) -> String {
        String(localized: "“\(volume.name)” is not connected")
    }

    static func offer(_ volume: MissingVolume, title: String) -> String {
        String(localized: "“\(title)” is on the network share “\(volume.name)”, which is not connected. Connect to it and play?")
    }

    static func connectByHand(_ volume: MissingVolume, title: String) -> String {
        String(localized: "“\(title)” is on the volume “\(volume.name)”, which is not connected. Plug in the drive or connect to the share in the Finder, then start the game again.")
    }

    static func failed(_ volume: MissingVolume) -> String {
        String(localized: "“\(volume.name)” could not be connected")
    }

    static func elsewhere(_ volume: MissingVolume) -> String {
        String(localized: "The share “\(volume.name)” is connected, but under another name than your game folders expect. Update your game folders in Preferences.")
    }
}

@MainActor
final class MissingVolumeAlertsImpl: MissingVolumeAlerting {
    private let window: @MainActor () -> NSWindow?

    init(window: @escaping @MainActor () -> NSWindow?) {
        self.window = window
    }

    func offersToConnect(_ volume: MissingVolume, toPlay title: String) async -> Bool {
        await show(
            MissingVolumeText.title, details: MissingVolumeText.offer(volume, title: title),
            buttons: [String(localized: "Connect"), String(localized: "Cancel")]
        ) == .alertFirstButtonReturn
    }

    func tell(_ message: String, details: String) async {
        _ = await show(message, details: details, buttons: [String(localized: "OK")])
    }

    private func show(_ message: String, details: String, buttons: [String]) async -> NSApplication.ModalResponse {
        guard let window = window() else { return .abort }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = details
        buttons.forEach { alert.addButton(withTitle: $0) }
        return await alert.beginSheetModal(for: window)
    }
}
