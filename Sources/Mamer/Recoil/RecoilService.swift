import Foundation

/// Recoil system entry point. Runs from app launch to quit:
/// connects to MAME's network output server, and per game session builds
/// the gun list from the driver registry and drives recoil/rumble/LEDs
/// from game outputs. Gun brands are pluggable — built-in drivers plus
/// JSON plugins from the plugins directory.
final class RecoilService: @unchecked Sendable {
    private let config: RecoilConfig
    private let queue = DispatchQueue(label: "mamer.recoil.service")
    private let client: MAMEOutputSession
    private let registry: LightGunDriverRegistry
    private let loadINI: (String) -> MAMEHookerINI?
    /// Resolves a persisted player number for a gun's USB product id
    /// (from the gun's own player switch); nil to fall back to positional
    /// assignment.
    private let playerForPID: ((Int32) -> Int?)?
    private var session: RecoilSession?
    private var started = false

    /// Written from the main thread, read on the service queue in `publish`;
    /// guard it so the two sides never race.
    private let statusLock = NSLock()
    private var statusHandler: ((String) -> Void)?
    private var sessionChangedHandler: ((Bool) -> Void)?

    var onStatus: ((String) -> Void)? {
        get {
            statusLock.lock()
            defer { statusLock.unlock() }
            return statusHandler
        }
        set {
            statusLock.lock()
            defer { statusLock.unlock() }
            statusHandler = newValue
        }
    }

    /// Reports true when a game session armed its guns (serial ports owned)
    /// and false when it disarmed. The idle LED layer uses this to yield.
    var onSessionChanged: ((Bool) -> Void)? {
        get {
            statusLock.lock()
            defer { statusLock.unlock() }
            return sessionChangedHandler
        }
        set {
            statusLock.lock()
            defer { statusLock.unlock() }
            sessionChangedHandler = newValue
        }
    }

    init(config: RecoilConfig,
         paths: AppPaths = .defaultPaths(),
         client: MAMEOutputSession = MAMEOutputSessionImpl(),
         registry: LightGunDriverRegistry? = nil,
         portScanner: PortScanning = IOKitScannerImpl(),
         loadPluginSpecs: (() -> [GenericDriverSpec])? = nil,
         loadINI: ((String) -> MAMEHookerINI?)? = nil,
         playerForPID: ((Int32) -> Int?)? = nil) {
        self.config = config
        self.client = client
        self.registry = registry ?? RecoilService.makeDefaultRegistry(
            loadPluginSpecs: loadPluginSpecs ?? { RecoilService.loadPlugins(paths: paths) },
            scanner: portScanner
        )
        self.loadINI = loadINI ?? RecoilService.defaultINILoader(paths: paths)
        self.playerForPID = playerForPID
    }

    func start() {
        queue.async { [self] in
            guard !self.started else { return }
            self.started = true
            self.client.onEvent = { [weak self] event in
                guard let self else { return }
                self.queue.async { self.handle(event) }
            }
            self.client.start(host: self.config.host, port: self.config.port)
            self.publish("Recoil: waiting for MAME (\(self.config.host):\(self.config.port))")
        }
    }

    func stop() {
        queue.async { [self] in
            guard self.started else { return }
            self.started = false
            self.client.stop()
            self.session?.end()
            self.session = nil
            self.notifySessionChanged(armed: false)
        }
    }

    // MARK: - Events (service queue)

    private func handle(_ event: MAMEOutputEvent) {
        // An event dispatched before stop() completed must not arm a session.
        guard started else { return }
        switch event {
        case .gameStart(let name):
            // MAME reports an empty session when no game is loaded.
            guard name != "___empty" else { return }
            // A reconnect can deliver gameStart without a gameStop; tear down
            // the old session so its serial ports are closed.
            session?.end()
            session = nil
            let ini = loadINI(name)
            let guns = buildGuns()
            guard !guns.isEmpty else {
                publish("Recoil: \(name) — no light guns detected")
                return
            }
            let session = RecoilSession(
                gameName: name,
                guns: guns,
                ini: ini,
                screenMode: screenModeAction(),
                log: { [weak self] message in
                    guard let self else { return }
                    self.publish(message)
                }
            )
            session.begin()
            self.session = session
            notifySessionChanged(armed: true)
            let labels = guns.map { device -> String in
                let brand = registry.driver(typeID: device.descriptor.driverTypeID)?.displayName ?? device.descriptor.driverTypeID
                return "\(device.descriptor.playerLabel) \(brand)"
            }.joined(separator: ", ")
            publish("Recoil: \(name) — armed \(labels)")
        case .gameStop(let name):
            session?.end()
            session = nil
            notifySessionChanged(armed: false)
            publish("Recoil: \(name) ended")
        case .output(let name, let value):
            session?.handleOutput(name: name, value: value)
        }
    }

    // MARK: - Gun list building

    /// Builds the player-ordered gun list: config slots first (pinned
    /// paths/drivers), then auto-detected guns from every registered driver.
    /// Duplicate serial paths are skipped so a pinned slot and detection
    /// never claim the same port twice.
    /// Builds the player-ordered gun list: config slots first (pinned
    /// paths/drivers), then auto-detected guns from every registered driver.
    /// Duplicate serial paths are skipped so a pinned slot and detection
    /// never claim the same port twice. Player assignment prefers the
    /// persisted per-PID assignment (read from the gun's own player
    /// switch), falling back to the positional slot for guns without one
    /// or on conflicts.
    private func buildGuns() -> [LightGunDevice] {
        var descriptors: [GunDeviceDescriptor] = []
        var claimedPaths: Set<String> = []

        for slot in config.gunSlots {
            guard let descriptor = descriptor(for: slot) else { continue }
            guard !claimedPaths.contains(descriptor.serialPath) else { continue }
            claimedPaths.insert(descriptor.serialPath)
            descriptors.append(descriptor)
        }

        for descriptor in registry.detectAll() where !claimedPaths.contains(descriptor.serialPath) {
            claimedPaths.insert(descriptor.serialPath)
            descriptors.append(descriptor)
        }

        var takenPlayers = Set<Int>()
        return descriptors.enumerated().compactMap { index, base -> LightGunDevice? in
            var descriptor = base
            if let persisted = playerForPID?(Int32(base.productID)), !takenPlayers.contains(persisted) {
                descriptor.playerIndex = persisted
            } else {
                descriptor.playerIndex = (1...descriptors.count).first { !takenPlayers.contains($0) } ?? index + 1
            }
            takenPlayers.insert(descriptor.playerIndex)
            descriptor.playerLabel = "P\(descriptor.playerIndex)"
            return registry.makeDevice(descriptor: descriptor)
        }
    }

    private func descriptor(for slot: RecoilGunSlotConfig) -> GunDeviceDescriptor? {
        if !slot.driver.isEmpty {
            // Pinned driver: path required (VID detection bypassed).
            guard !slot.serialPath.isEmpty,
                  let descriptor = registry.descriptor(typeID: slot.driver, serialPath: slot.serialPath) else {
                publish("Recoil: unknown driver or missing path for slot (driver: \(slot.driver), path: \(slot.serialPath))")
                return nil
            }
            return descriptor
        }
        if !slot.serialPath.isEmpty {
            // Path pinned, driver auto: resolve by matching detection.
            let detected = registry.detectAll()
            if let match = detected.first(where: { $0.serialPath == slot.serialPath }) {
                return match
            }
            publish("Recoil: pinned path \(slot.serialPath) not found among detected guns")
            return nil
        }
        return nil
    }

    private func screenModeAction() -> GunAction? {
        switch config.screenMode.lowercased() {
        case "16:9", "169", "wide": return .screen16x9
        case "4:3", "43": return .screen4x3
        default: return nil
        }
    }

    private func publish(_ text: String) {
        let handler = onStatus
        DispatchQueue.main.async { handler?(text) }
    }

    private func notifySessionChanged(armed: Bool) {
        let handler = onSessionChanged
        DispatchQueue.main.async { handler?(armed) }
    }
    // MARK: - Default wiring

    /// Built-in drivers plus JSON plugins from the plugins directory.
    /// Drivers scan ports through `scanner`, so tests can inject fakes.
    static func makeDefaultRegistry(loadPluginSpecs: @escaping () -> [GenericDriverSpec],
                                    scanner: PortScanning = IOKitScannerImpl()) -> LightGunDriverRegistry {
        let registry = LightGunDriverRegistry()
        registry.register(RS3ReaperDriver(scanner: scanner))
        registry.register(RetroShooterPistolDriver())
        registry.register(OpenFIREProtocolDriver(scanner: scanner))
        for spec in loadPluginSpecs() {
            registry.register(GenericSerialDriver(spec: spec, scanner: scanner))
        }
        return registry
    }

    static func loadPlugins(paths: AppPaths = .defaultPaths()) -> [GenericDriverSpec] {
        GenericDriverLoader.load(paths: paths) { file, error in
            NSLog("Recoil: skipping plugin %@: %@", file, error.localizedDescription)
        }
    }

    /// Loads "<support>/ini/<game>.ini" when present. A missing file is
    /// normal (most games have no INI); a file that exists but does not
    /// parse is reported through `log` so a corrupt INI is never silently
    /// treated as "no recoil rules".
    static func defaultINILoader(paths: AppPaths = .defaultPaths(),
                                 log: @escaping (String) -> Void = { NSLog("%@", $0) }) -> (String) -> MAMEHookerINI? {
        let iniDirectory = paths.supportDirectory.appendingPathComponent("ini", isDirectory: true)
        return { game in
            let url = iniDirectory.appendingPathComponent(game + ".ini")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            guard let ini = MAMEHookerINIParser.parse(text) else {
                log("Recoil: \(game).ini exists but does not parse; ignoring it")
                return nil
            }
            return ini
        }
    }
}
