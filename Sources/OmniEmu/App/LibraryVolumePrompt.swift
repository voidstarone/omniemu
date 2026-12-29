import AppKit

/// Looks after the volume registry away from the main thread: a network
/// share that stopped answering holds up whoever asks about it.
actor LibraryVolumeSurvey {
    private let disk: FileSystem & VolumeListing
    /// What the Mac says about the volume a file is on.
    private let classifier: @Sendable (URL) -> VolumeInspector.Descriptor?
    private let makeTracker: @Sendable () -> LibraryVolumeTracker
    /// Created on the first refresh, which reads the registry from disk.
    private lazy var tracker = makeTracker()

    init(
        disk: FileSystem & VolumeListing,
        classifier: @escaping @Sendable (URL) -> VolumeInspector.Descriptor?,
        makeTracker: @escaping @Sendable () -> LibraryVolumeTracker
    ) {
        self.disk = disk
        self.classifier = classifier
        self.makeTracker = makeTracker
    }

    func refresh(from entries: [GameDefinition], referencedRoots: Set<String>) {
        tracker.refresh(from: entries, referencedRoots: referencedRoots, classifier: classifier)
    }

    func missingVolumes(entries: [GameDefinition], referencedRoots roots: Set<String>) -> [LibraryVolume] {
        let volumes = disk.mountedVolumes()
        let mounted = (roots: Set(volumes.map(\.rootPath)), uuids: Set(volumes.compactMap(\.uuid)))
        var missing = tracker.missingVolumes(mountedRootPaths: mounted.roots, mountedUUIDs: mounted.uuids)
        // A referenced volume the registry has never seen mounted (first run
        // with the drive unplugged) still gets a prompt entry, named from
        // its mount path and counted from the cached entries.
        missing += LibraryVolumeTracker.missingPlaceholders(
            referencedRoots: roots,
            entries: entries,
            mountedRootPaths: mounted.roots,
            recordedRoots: Set(missing.map(\.rootPath))
        )
        return missing.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Rechecks just before the prompt: a volume can mount while the app
    /// starts, and a share remounted under a new name stays reachable.
    func stillMissing(_ volumes: [LibraryVolume], mediaDirectoryPaths: [String]) -> [LibraryVolume] {
        LibraryVolumeTracker.stillMissing(
            volumes,
            mountedRootPaths: disk.mountedVolumeRoots(),
            mediaDirectoryPaths: mediaDirectoryPaths,
            directoryExists: { [disk] in disk.fileExists(atPath: $0) }
        )
    }
}

/// Keeps the persisted volume registry current and, once per launch, asks
/// the user to connect game volumes the library references but cannot
/// reach.
@MainActor
final class LibraryVolumePrompt {
    private let library: GameLibrary
    private let survey: LibraryVolumeSurvey
    /// Emulators of the current config (they can change in Preferences).
    private let currentEmulators: @MainActor () -> [EmulatorConfig]
    private var promptShown = false
    private var refreshing: Task<Void, Never>?
    /// The library changed during a refresh.
    private var needsRefresh = false

    init(library: GameLibrary, survey: LibraryVolumeSurvey, currentEmulators: @escaping @MainActor () -> [EmulatorConfig]) {
        self.library = library
        self.survey = survey
        self.currentEmulators = currentEmulators
    }

    /// Refreshes the registry from the current library and prompts once per
    /// launch when a referenced volume is disconnected. Returns at once.
    /// Requests during a refresh become one more: a share that hangs must
    /// not pile them up.
    func refreshAndPrompt() {
        needsRefresh = true
        guard refreshing == nil else { return }
        refreshing = Task { [weak self] in
            while let self, self.needsRefresh {
                self.needsRefresh = false
                await self.refresh()
            }
            self?.refreshing = nil
        }
    }

    private func refresh() async {
        let emulators = currentEmulators()
        let roots = LibraryVolumeTracker.referencedVolumeRoots(
            mediaDirectories: emulators.flatMap(\.mediaDirectories),
            artworkDirectories: emulators.flatMap(\.artworkDirectories)
        )
        let entries = library.entries
        // Before the refresh, which waits for every volume to answer.
        if !promptShown {
            let missing = await survey.missingVolumes(entries: entries, referencedRoots: roots)
            if !missing.isEmpty {
                promptShown = true
                await present(missing)
            }
        }
        await survey.refresh(from: entries, referencedRoots: roots)
    }

    private func present(_ volumes: [LibraryVolume]) async {
        let mediaPaths = currentEmulators().flatMap(\.mediaDirectories)
            .map { ($0.path as NSString).expandingTildeInPath }
        let stillMissing = await survey.stillMissing(volumes, mediaDirectoryPaths: mediaPaths)
        guard !stillMissing.isEmpty else {
            NSLog("OmniEmu: volume prompt skipped; volume mounted during startup, rescanning")
            library.scan()
            return
        }
        NSLog("OmniEmu: prompting to mount disconnected volumes: %@", stillMissing.map(\.name).joined(separator: ", "))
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
