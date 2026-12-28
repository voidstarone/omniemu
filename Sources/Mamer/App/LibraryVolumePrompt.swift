import AppKit

/// Keeps the persisted volume registry current and, once per launch, asks
/// the user to connect game volumes the library references but cannot
/// reach.
@MainActor
final class LibraryVolumePrompt {
    private let library: GameLibrary
    private let makeTracker: @MainActor () -> LibraryVolumeTracker
    private let disk: FileSystem & VolumeListing
    /// What the Mac says about the volume a file is on.
    private let classifier: @Sendable (URL) -> VolumeInspector.Descriptor?
    /// Emulators of the current config (they can change in Preferences).
    private let currentEmulators: @MainActor () -> [EmulatorConfig]
    /// Created on the first refresh: the registry is read from disk then,
    /// not when the launch services are assembled.
    private lazy var tracker = makeTracker()
    private var promptShown = false

    init(
        library: GameLibrary,
        disk: FileSystem & VolumeListing,
        classifier: @escaping @Sendable (URL) -> VolumeInspector.Descriptor?,
        makeTracker: @escaping @MainActor () -> LibraryVolumeTracker,
        currentEmulators: @escaping @MainActor () -> [EmulatorConfig]
    ) {
        self.disk = disk
        self.classifier = classifier
        self.library = library
        self.makeTracker = makeTracker
        self.currentEmulators = currentEmulators
    }

    /// Refreshes the registry from the current library and prompts once per
    /// launch when a referenced volume is disconnected.
    func refreshAndPrompt() {
        let emulators = currentEmulators()
        let roots = LibraryVolumeTracker.referencedVolumeRoots(
            mediaDirectories: emulators.flatMap(\.mediaDirectories),
            artworkDirectories: emulators.flatMap(\.artworkDirectories)
        )
        tracker.refresh(from: library.entries, referencedRoots: roots, classifier: classifier)
        guard !promptShown else { return }
        let missing = missingVolumes(referencedRoots: roots)
        guard !missing.isEmpty else { return }
        promptShown = true
        presentAlert(for: missing)
    }

    private func missingVolumes(referencedRoots roots: Set<String>) -> [LibraryVolume] {
        let volumes = disk.mountedVolumes()
        let mounted = (roots: Set(volumes.map(\.rootPath)), uuids: Set(volumes.compactMap(\.uuid)))
        var missing = tracker.missingVolumes(mountedRootPaths: mounted.roots, mountedUUIDs: mounted.uuids)
        // A referenced volume the registry has never seen mounted (first run
        // with the drive unplugged) still gets a prompt entry, named from
        // its mount path and counted from the cached entries.
        let recordedRoots = Set(missing.map(\.rootPath))
        missing += LibraryVolumeTracker.missingPlaceholders(
            referencedRoots: roots,
            entries: library.entries,
            mountedRootPaths: mounted.roots,
            recordedRoots: recordedRoots
        )
        missing.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return missing
    }

    private func presentAlert(for volumes: [LibraryVolume]) {
        // Recheck at show time: a volume can mount while the app starts, and
        // a share remounted under a new name stays reachable to the scanner.
        // Skip the prompt entirely and load the games instead.
        let mediaPaths = currentEmulators().flatMap(\.mediaDirectories)
            .map { ($0.path as NSString).expandingTildeInPath }
        let stillMissing = LibraryVolumeTracker.stillMissing(
            volumes,
            mountedRootPaths: disk.mountedVolumeRoots(),
            mediaDirectoryPaths: mediaPaths,
            directoryExists: { [disk] in disk.fileExists(atPath: $0) }
        )
        guard !stillMissing.isEmpty else {
            NSLog("Mamer: volume prompt skipped; volume mounted during startup, rescanning")
            library.scan()
            return
        }
        NSLog("Mamer: prompting to mount disconnected volumes: %@", stillMissing.map(\.name).joined(separator: ", "))
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = MissingVolumesMessage.title(count: stillMissing.count)
        alert.informativeText = MissingVolumesMessage.body(for: stillMissing)
        alert.addButton(withTitle: String(localized: "Rescan"))
        alert.addButton(withTitle: String(localized: "Continue Without It"))
        if alert.runModal() == .alertFirstButtonReturn {
            library.scan()
        }
    }
}

/// Wording of the "connect the game volumes" prompt. Pure.
enum MissingVolumesMessage {
    static func title(count: Int) -> String {
        count == 1 ? String(localized: "Connect the game volume") : String(localized: "Connect the game volumes")
    }

    static func body(for volumes: [LibraryVolume]) -> String {
        let lines = volumes.map(line(for:)).joined(separator: "\n")
        return String(localized: "Games on the following volumes are unavailable:\n\n\(lines)\n\nPlug in the drive or mount the share, then click Rescan to load its games. If the volume is connected under a different name, update your game folders in Preferences.")
    }

    static func line(for volume: LibraryVolume) -> String {
        var parts = [String]()
        if volume.gameCount > 0 { parts.append(String(localized: "\(volume.gameCount) games")) }
        if volume.biosCount > 0 { parts.append(String(localized: "\(volume.biosCount) BIOS files")) }
        let suffix = parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
        return "• \(volume.name)\(suffix)"
    }
}
