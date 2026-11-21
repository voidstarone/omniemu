import Foundation

extension Notification.Name {
    /// Posted (on the main thread) when a thumbnail download finishes.
    static let artworkDownloaded = Notification.Name("MamerArtworkDownloaded")
}

/// Downloads missing game thumbnails from libretro-thumbnails (GitHub raw)
/// into Application Support/Mamer/artwork/<emulator>/<shortName>.png.
/// One request at a time to stay polite to the remote host.
final class ArtworkFetcher: @unchecked Sendable {
    private let thumbnailSystems: [String: String]
    private let paths: AppPaths
    private let fs: FileSystem
    private let resolver: ArtworkResolver?
    private let queue = OperationQueue()
    private let session: URLSession
    private var failed: Set<String> = []
    private let failedLock = NSLock()
    private var outstanding: Set<String> = []
    private let outstandingLock = NSLock()

    private static let baseURL = "https://raw.githubusercontent.com/libretro-thumbnails"

    /// Image kinds tried in order. Snaps match the current cell look; titles
    /// and boxarts fill in when a snap does not exist.
    private static let imageKinds = ["Named_Snaps", "Named_Titles", "Named_Boxarts"]

    private enum FetchOutcome {
        case success(Data)
        /// HTTP 404: the game has no thumbnail, so don't retry this session.
        case notFound
        /// Network, HTTP status or other failure worth retrying later.
        case failure(String)
    }

    init(thumbnailSystems: [String: String], resolver: ArtworkResolver? = nil, paths: AppPaths = .defaultPaths(), fs: FileSystem = DefaultFileSystem()) {
        self.thumbnailSystems = thumbnailSystems
        self.resolver = resolver
        self.paths = paths
        self.fs = fs
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    /// Enqueues downloads for every game that has no local artwork yet.
    func fetchMissing(for games: [GameDefinition]) {
        for game in games {
            guard !game.isBios else { continue } // bios roms have no artwork
            guard systemDirectory(for: game) != nil else { continue }
            guard resolver?.url(emulatorID: game.emulatorID, shortName: game.shortName) == nil else { continue }
            guard !isFailed(game) else { continue }
            guard !isOutstanding(game) else { continue }
            markOutstanding(game, outstanding: true)
            queue.addOperation { [weak self] in
                self?.download(game)
            }
        }
    }

    private func download(_ game: GameDefinition) {
        defer { markOutstanding(game, outstanding: false) }
        guard let system = systemDirectory(for: game) else { return }
        let encodedSystem = system.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? system

        // Only a 404 for every candidate name in every image kind is
        // permanent. Network errors and failed disk writes leave the game
        // retryable for the next scan.
        var sawTransientFailure = false
        for kind in Self.imageKinds {
            for name in Self.candidateNames(for: game) {
                let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
                guard let url = URL(string: "\(Self.baseURL)/\(encodedSystem)/master/\(kind)/\(encodedName).png") else {
                    NSLog("Artwork: invalid thumbnail URL for game %@ (name: %@)", game.id, name)
                    sawTransientFailure = true
                    continue
                }
                switch fetch(url: url) {
                case .success(let data):
                    if !save(data, for: game) {
                        sawTransientFailure = true
                    }
                    return
                case .notFound:
                    NSLog("Artwork: no %@ (%@) for game %@", kind, name, game.id)
                case .failure(let message):
                    NSLog("Artwork: download failed for game %@ (name: %@): %@", game.id, name, message)
                    sawTransientFailure = true
                }
            }
        }
        if !sawTransientFailure {
            markFailed(game)
        }
    }

    @discardableResult
    private func save(_ data: Data, for game: GameDefinition) -> Bool {
        do {
            let dir = paths.downloadedArtworkDirectory.appendingPathComponent(game.emulatorID)
            try fs.createDirectory(at: dir, withIntermediateDirectories: true)
            try fs.writeData(data, to: dir.appendingPathComponent("\(game.shortName).png"), options: .atomic)
            resolver?.invalidate(emulatorID: game.emulatorID, shortName: game.shortName)
            DispatchQueue.main.async {
                NotificationCenter.default.post(
                    name: .artworkDownloaded,
                    object: nil,
                    userInfo: ["emulator": game.emulatorID, "name": game.shortName]
                )
            }
            return true
        } catch {
            NSLog("Artwork: failed to save thumbnail for game %@: %@", game.id, error.localizedDescription)
            return false
        }
    }

    private func fetch(url: URL) -> FetchOutcome {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30

        final class ResultBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value: FetchOutcome = .failure("request did not complete")
            func set(_ v: FetchOutcome) {
                lock.lock()
                value = v
                lock.unlock()
            }
            var outcome: FetchOutcome {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        let box = ResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        session.dataTask(with: request) { data, response, error in
            if let error {
                box.set(.failure(error.localizedDescription))
            } else if let http = response as? HTTPURLResponse {
                if http.statusCode == 404 {
                    box.set(.notFound)
                } else if http.statusCode != 200 {
                    box.set(.failure("HTTP \(http.statusCode)"))
                } else if let data, !data.isEmpty {
                    box.set(.success(data))
                } else {
                    box.set(.failure("empty response"))
                }
            } else if let data, !data.isEmpty {
                box.set(.success(data))
            } else {
                box.set(.failure("empty response"))
            }
            semaphore.signal()
        }.resume()
        semaphore.wait()
        return box.outcome
    }

    /// libretro-thumbnails keys files by game title with several separator
    /// conventions. Try them in order; the first hit wins. Clones fall back
    /// to the parent title, whose thumbnail is far more likely to exist.
    private static func candidateNames(for game: GameDefinition) -> [String] {
        var candidates: [String] = []
        var seen = Set<String>()
        func add(_ name: String) {
            if seen.insert(name).inserted {
                candidates.append(name)
            }
        }
        func addTitleVariants(_ title: String, shortName: String) {
            guard title != shortName else { return }
            add(title)
            add(title.replacingOccurrences(of: ": ", with: "_ "))
            add(title.replacingOccurrences(of: ": ", with: " - "))
            add(title.replacingOccurrences(of: ":", with: "_"))
        }
        addTitleVariants(game.title, shortName: game.shortName)
        if let parentTitle = game.cloneOfTitle {
            addTitleVariants(parentTitle, shortName: game.cloneOf ?? game.shortName)
        }
        add(game.shortName)
        if let cloneOf = game.cloneOf {
            add(cloneOf)
        }
        return candidates
    }

    private func systemDirectory(for game: GameDefinition) -> String? {
        if let exact = thumbnailSystems[game.systemKey] {
            return exact
        }
        // Arcade games group by source file; fall back to the emulator-wide
        // entry, e.g. "mame:" -> "MAME".
        return thumbnailSystems["\(game.emulatorID):"]
    }

    private func markFailed(_ game: GameDefinition) {
        failedLock.lock()
        failed.insert(game.id)
        failedLock.unlock()
    }

    private func isFailed(_ game: GameDefinition) -> Bool {
        failedLock.lock()
        defer { failedLock.unlock() }
        return failed.contains(game.id)
    }

    private func markOutstanding(_ game: GameDefinition, outstanding: Bool) {
        outstandingLock.lock()
        if outstanding {
            self.outstanding.insert(game.id)
        } else {
            self.outstanding.remove(game.id)
        }
        outstandingLock.unlock()
    }

    private func isOutstanding(_ game: GameDefinition) -> Bool {
        outstandingLock.lock()
        defer { outstandingLock.unlock() }
        return outstanding.contains(game.id)
    }
}
