import Foundation

/// The library as dropped games reach it.
@MainActor
protocol ImportedGameListing: AnyObject {
    var emulatorSelection: ConsoleEmulatorSelection { get }
    var entries: [GameDefinition] { get }
    var consoleNames: ConsoleNames { get }
    func scan(consoleKey: String)
    /// Lets files the user adds list even if they were removed before.
    func welcomeBack(_ files: [URL])
}

extension GameLibrary: ImportedGameListing {}

/// Shows work on dropped files that takes a while.
@MainActor
protocol ImportActivityShowing {
    func show(_ progress: LocalCopyProgress)
    func close()
}

/// A choice put to the user.
struct ImportOption: Equatable {
    let id: String
    let title: String
}

/// Asks and tells the user about dropped games. Every question can be
/// turned down with nil.
@MainActor
protocol GameImportPrompting {
    func chooseConsole(for files: [String], among consoles: [ImportOption]) -> String?
    func chooseEmulator(for console: String, among emulators: [ImportOption]) -> String?
    func chooseFolder(for console: String, among folders: [ImportFolder]) -> ImportFolder?
    /// - Parameter problem: What was wrong with the last choice.
    func chooseBIOS(_ need: BIOSNeed, console: String, game: String, problem: String?) -> [URL]?
    func showActivity(_ heading: String, onCancel: @escaping () -> Void) -> ImportActivityShowing
    func report(_ report: GameImportReport)
}

/// How a drop went, where there is something to say.
struct GameImportReport: Equatable {
    var stored = 0
    var notes: [String] = []
    var problems: [String] = []

    var isWorthShowing: Bool { !notes.isEmpty || !problems.isEmpty }
}

/// Takes files dropped onto the library.
@MainActor
protocol DropImporting: AnyObject {
    func importDropped(_ urls: [URL])
}

/// Stores dropped games: tells what they are, asks where that is not
/// clear, copies them into their console's folder, lists them and sees to
/// their BIOS. One drop after another; everything on disk happens off the
/// main actor.
@MainActor
final class GameImportCoordinator: DropImporting {
    struct Services: Sendable {
        let analyzer: DropAnalyzing
        let importer: GameImporting
        let destinations: ImportDestinationFinding
        let bios: ConsoleBIOSManaging
        let support: ConsoleSupportStoring
    }

    private let services: Services
    private let prompts: GameImportPrompting
    private weak var library: ImportedGameListing?
    private let currentConfig: () -> AppConfig?
    /// Saves a changed config and has the running app take it over.
    private let applyConfig: (AppConfig) -> Void
    /// Installs PlayStation 3 packages.
    var onPackages: (([URL]) -> Void)?
    private var last: Task<Void, Never>?

    init(
        services: Services, prompts: GameImportPrompting, library: ImportedGameListing,
        currentConfig: @escaping () -> AppConfig?, applyConfig: @escaping (AppConfig) -> Void
    ) {
        self.services = services
        self.prompts = prompts
        self.library = library
        self.currentConfig = currentConfig
        self.applyConfig = applyConfig
    }

    func importDropped(_ urls: [URL]) {
        let previous = last
        last = Task { [weak self] in
            await previous?.value
            await self?.run(urls)
        }
    }

    /// Returns once every drop so far is dealt with.
    func finish() async { await last?.value }

    // MARK: - One drop

    private func run(_ urls: [URL]) async {
        var report = GameImportReport()
        let analyzer = services.analyzer
        guard let analysis = try? await perform(String(localized: "Looking at the dropped files…"), { _ in
            try analyzer.analyze(urls)
        }) else { return }
        report.problems = analysis.problems
        if !analysis.unsupported.isEmpty {
            let names = analysis.unsupported.map(\.lastPathComponent).joined(separator: "\n")
            report.problems.append(String(localized: "OmniEmu does not know these files:\n\(names)"))
        }
        if !analysis.packages.isEmpty { onPackages?(analysis.packages) }
        await store(analysis.bios, report: &report)
        let tasks = await tasks(for: analysis.games, report: &report)
        let stored = await copy(tasks, report: &report)
        settle(stored.filter(\.isInFolder).map(\.task), report: &report)
        if report.isWorthShowing { prompts.report(report) }
        await askForBIOS(stored.map(\.task))
    }

    private func title(_ key: String) -> String {
        let console = ConsoleCatalog.console(forKey: key)
        return library?.consoleNames.name(of: console) ?? console.title
    }

    // MARK: - Deciding

    private struct ImportTask {
        let game: DroppedGame
        let console: String
        let emulatorID: String
        /// The console had no emulator before.
        let picksEmulator: Bool
        let folder: ImportFolder
        let job: GameImportJob
        let gameFolders: [URL]
    }

    private func tasks(for games: [DroppedGame], report: inout GameImportReport) async -> [ImportTask] {
        guard let library, let config = currentConfig() else { return [] }
        let selection = library.emulatorSelection
        var byConsole: [String: [DroppedGame]] = [:]
        for (detected, games) in Self.grouped(games) {
            let playable = detected.consoles.filter { selection.runner(for: $0) != .none }
            guard !playable.isEmpty else {
                let consoles = detected.consoles.map(title).joined(separator: ", ")
                report.problems += games.map {
                    String(localized: "“\($0.url.lastPathComponent)” was not added: no emulator that is set up plays \(consoles) games.")
                }
                continue
            }
            // One that cannot be played is still what the file may be, so a
            // doubtful file is asked about even when a single console is left.
            let console = detected.isCertain ? playable.first : prompts.chooseConsole(
                for: games.map(\.url.lastPathComponent), among: playable.map { ImportOption(id: $0, title: title($0)) }
            )
            if let console { byConsole[console, default: []] += games }
        }
        var tasks: [ImportTask] = []
        for (console, games) in byConsole.sorted(by: { $0.key < $1.key }) {
            tasks += await self.tasks(for: games, console: console, selection: selection, config: config, report: &report)
        }
        return tasks
    }

    /// Files about which there is the same question to ask.
    private static func grouped(_ games: [DroppedGame]) -> [(DetectedGame, [DroppedGame])] {
        games.reduce(into: []) { groups, game in
            if let index = groups.firstIndex(where: {
                $0.0.consoles == game.detected.consoles && $0.0.isCertain == game.detected.isCertain
            }) {
                groups[index].1.append(game)
            } else {
                groups.append((game.detected, [game]))
            }
        }
    }

    private func tasks(
        for games: [DroppedGame], console: String, selection: ConsoleEmulatorSelection, config: AppConfig,
        report: inout GameImportReport
    ) async -> [ImportTask] {
        guard let runner = chooseRunner(for: console, selection: selection, config: config),
              let backend = EmulatorBackend.backend(id: runner.id) else { return [] }
        let playable = games.filter { game in
            let isPlayable = backend.storedType(of: game, console: console).isPlayable
            if !isPlayable {
                let type = game.isFolder ? String(localized: "folders") : ".\(game.url.pathExtension)"
                report.problems.append(String(
                    localized: "“\(game.url.lastPathComponent)” was not added: \(backend.displayName) cannot open \(type) for \(title(console))."
                ))
            }
            return isPlayable
        }
        guard !playable.isEmpty else { return [] }

        let storage = config.storage, destinations = services.destinations
        let platform = config.platforms.first { $0.key == console } ?? PlatformConfig(key: console)
        let destination = await Task.detached { destinations.destination(for: platform, storage: storage) }.value
        guard let folder = chooseFolder(destination, console: console, report: &report) else { return [] }
        return playable.map { game in
            ImportTask(
                game: game, console: console, emulatorID: runner.id, picksEmulator: runner.picks, folder: folder,
                job: GameImportJob(
                    folder: folder.url, keepsName: backend.keepsNames(of: console),
                    fileType: backend.storedType(of: game, console: console).fileType
                ),
                gameFolders: (platform.gameFolders(in: storage) + [folder.url.path]).map {
                    URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true)
                }
            )
        }
    }

    private func chooseRunner(
        for console: String, selection: ConsoleEmulatorSelection, config: AppConfig
    ) -> (id: String, picks: Bool)? {
        switch selection.runner(for: console) {
        case .none: return nil
        case .emulator(let id, let picks): return (id, picks)
        case .choice(let ids):
            let options = ids.map { id in
                ImportOption(id: id, title: config.emulators.first { $0.id == id }?.displayName ?? id)
            }
            return prompts.chooseEmulator(for: title(console), among: options).map { ($0, true) }
        }
    }

    private func chooseFolder(
        _ destination: ImportDestination, console: String, report: inout GameImportReport
    ) -> ImportFolder? {
        switch destination {
        case .folder(let folder): return folder
        case .choice(let folders): return prompts.chooseFolder(for: title(console), among: folders)
        case .unavailable(let folders):
            let paths = folders.map(\.path).joined(separator: "\n")
            report.problems.append(String(
                localized: "\(title(console)) games were not added: their folder is not connected.\n\(paths)"
            ))
            return nil
        }
    }

    // MARK: - Copying

    private struct Stored {
        let task: ImportTask
        /// Not somewhere else in the library.
        let isInFolder: Bool
    }

    private func copy(_ tasks: [ImportTask], report: inout GameImportReport) async -> [Stored] {
        guard !tasks.isEmpty else { return [] }
        let importer = services.importer
        let known = Dictionary(grouping: library?.entries ?? [], by: \.consoleKey).mapValues { $0.map(\.mediaURL) }
        var stored: [Stored] = []
        for (index, task) in tasks.enumerated() {
            let name = task.game.url.lastPathComponent
            let heading = tasks.count == 1
                ? String(localized: "Copying \(name)…")
                : String(localized: "Copying \(name) (\(index + 1) of \(tasks.count))…")
            do {
                let elsewhere = (known[task.console] ?? []).filter { $0.lastPathComponent.lowercased() == name.lowercased() }
                let outcome = try await perform(heading) { progress in
                    try importer.copy(task.game, as: task.job, known: elsewhere, progress: progress)
                }
                library?.welcomeBack([outcome.url])
                switch outcome {
                case .stored:
                    report.stored += 1
                    stored.append(Stored(task: task, isInFolder: true))
                case .alreadyThere(let url):
                    report.notes.append(String(localized: "“\(name)” is in the library already:\n\(url.path)"))
                    stored.append(Stored(task: task, isInFolder: url.path.hasPrefix(task.folder.url.path + "/")))
                }
            } catch is CancellationError {
                break
            } catch {
                report.problems.append(String(localized: "“\(name)” could not be added: \(error.localizedDescription)"))
            }
        }
        return stored
    }

    /// Runs `work` off the main actor, with a way for the user to stop it.
    private func perform<Result: Sendable>(
        _ heading: String,
        _ work: @escaping @Sendable (@escaping @Sendable (LocalCopyProgress) -> Void) throws -> Result
    ) async throws -> Result {
        let (updates, continuation) = AsyncStream.makeStream(of: LocalCopyProgress.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task.detached(priority: .userInitiated) {
            defer { continuation.finish() }
            return try work { continuation.yield($0) }
        }
        let activity = prompts.showActivity(heading) { task.cancel() }
        defer { activity.close() }
        for await progress in updates { activity.show(progress) }
        return try await task.value
    }

    // MARK: - Afterwards

    /// Lists the new games. What the user has to find in Preferences after
    /// that is stored: a console that was not listed, its emulator, and the
    /// default folder where every folder had been removed.
    private func settle(_ tasks: [ImportTask], report: inout GameImportReport) {
        guard !tasks.isEmpty, let config = currentConfig() else { return }
        var updated = config
        for task in tasks {
            updated.settle(
                console: task.console, usesDefaultFolder: task.folder.isDefault,
                emulatorID: task.picksEmulator ? task.emulatorID : nil
            )
        }
        let restored = Dictionary(grouping: tasks.filter { task in
            task.folder.isDefault && config.platforms.contains { $0.key == task.console && !$0.usesDefaultFolder }
        }, by: \.console)
        for (console, tasks) in restored.sorted(by: { $0.key < $1.key }) {
            report.notes.append(String(
                localized: "\(title(console)) had no game folder, so OmniEmu uses the default one again:\n\(tasks[0].folder.url.path)"
            ))
        }
        if !AppConfigChanges.matches(updated, config) { applyConfig(updated) }
        // Other folders or emulators rescan by themselves.
        if !AppConfigChanges.foundGamesChanged(config, updated) {
            Set(tasks.map(\.console)).sorted().forEach { library?.scan(consoleKey: $0) }
        }
    }

    // MARK: - BIOS

    /// Dropped BIOS files go to their console's support folder, and to the
    /// player that runs the console.
    private func store(_ files: [DroppedBIOS], report: inout GameImportReport) async {
        guard let library else { return }
        let bios = services.bios, support = services.support
        for file in files {
            let console = file.consoleKey
            let emulatorID = library.emulatorSelection.emulatorID(for: console)
            let query = BIOSQuery(consoleKey: console, region: nil, gameName: "", gameFolders: [])
            let failure = await Task.detached { () -> String? in
                do {
                    try support.keep([file.file], of: console)
                } catch {
                    return error.localizedDescription
                }
                if let emulatorID { _ = bios.add([file.file.url], for: query, emulatorID: emulatorID) }
                return nil
            }.value
            let name = file.file.url.lastPathComponent
            if let failure {
                report.problems.append(String(localized: "“\(name)” could not be added: \(failure)"))
            } else {
                report.notes.append(String(
                    localized: "“\(name)” is a BIOS file for \(title(console)). It was copied to:\n\(support.folder(of: console).path)"
                ))
            }
        }
    }

    /// Asks once per console and region for what its player still lacks.
    private func askForBIOS(_ tasks: [ImportTask]) async {
        var asked: [(emulatorID: String, need: BIOSNeed)] = []
        let bios = services.bios
        for task in tasks {
            let query = BIOSQuery(
                consoleKey: task.console, region: task.game.region, gameName: task.game.name, gameFolders: task.gameFolders,
                gameType: task.game.isFolder ? "" : task.game.url.pathExtension
            )
            let emulatorID = task.emulatorID
            guard var need = await Task.detached(operation: { bios.need(for: query, emulatorID: emulatorID) }).value,
                  !asked.contains(where: { $0.emulatorID == emulatorID && $0.need == need }) else { continue }
            asked.append((emulatorID, need))
            var problem: String?
            while let picked = prompts.chooseBIOS(need, console: title(need.consoleKey), game: task.game.name, problem: problem) {
                guard !picked.isEmpty else { break }
                let (isRight, rest) = await Task.detached {
                    (bios.add(picked, for: query, emulatorID: emulatorID), bios.need(for: query, emulatorID: emulatorID))
                }.value
                if isRight, let rest {
                    need = rest
                    problem = String(localized: "Added. Still missing: \(rest.examples.formatted(.list(type: .and))).")
                    continue
                }
                if isRight {
                    let folder = services.support.folder(of: need.consoleKey).path
                    prompts.report(GameImportReport(notes: [
                        String(localized: "The \(title(need.consoleKey)) BIOS is ready. A copy is kept in:\n\(folder)"),
                    ]))
                    break
                }
                problem = String(localized: "That is not the BIOS this game needs. The copy may be damaged, for another region or a different version.")
            }
        }
    }
}
