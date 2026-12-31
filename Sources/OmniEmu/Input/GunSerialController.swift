import Foundation
import GunCalibrationLib

/// Serial control of RS3 Reaper guns outside game sessions. Two LED
/// phases:
///
/// 1. Player window (first 30 s after the controller starts): the side
///    LEDs show the gun's player number — "Z1"/"Z2" fire once and light
///    that many LEDs, so the lit count doubles as the player indicator.
///    One fire per gun at startup is the cost of a player display; the
///    Z commands have no fire-free LED write.
/// 2. Fire-lights mode (after the window): "ZR" hands the LEDs back to
///    the firmware, which animates the fire lights on every trigger pull
///    with no serial traffic and no recoil. Idle LEDs are dark.
///
/// Guns that attach after the window enter fire-lights mode directly, so
/// hotplugging never fires a gun. Trigger pulls during the player window
/// replay the player command (fire + count); during fire-lights mode the
/// firmware handles the animation itself. Games and aim calibration
/// suspend the controller so RecoilSession (the game's own feedback) owns
/// the ports exclusively. Future gun serial functions (ZJ/ZM mode
/// switching, screen modes) ride the same queue.
///
/// All work is best-effort: commands are tried and failures logged, so a
/// gun without a serial port or with firmware quirks never breaks input.
///
/// Thread safety: every mutable property is read and written only on
/// `queue` (a serial queue), and every public entry point hops onto it,
/// so instances are safe to share across threads.
final class GunSerialController: @unchecked Sendable {
    private struct OpenPort {
        let path: String
        let serial: SerialPortWriting
        let player: Int
        /// HID id of the attached gun this port serves; trigger pulls route
        /// by id so a misassigned player number can never cross-fire guns.
        let gunID: UInt64
    }

    private let queue: DispatchQueue
    private let scanner: PortScanning
    private let playerForPID: (Int32) -> Int?
    private let makeSerial: () -> SerialPortWriting
    private let log: (String) -> Void

    /// Guns the HID pipeline currently reports, in attach order.
    private var attached: [GunAttachEvent] = []
    /// Open serial ports keyed by device path.
    private var openPorts: [String: OpenPort] = [:]
    /// Owners currently holding the ports away from the controller (a
    /// game launch, an armed MAME session, aim calibration), keyed by the
    /// reason each passed to `suspend(for:)`. The ports stay closed until
    /// the set is empty, so one owner finishing cannot reopen them under
    /// another that still needs them.
    private var suspendReasons: Set<String> = []
    private var isSuspended: Bool { !suspendReasons.isEmpty }
    /// True once the player window elapsed: guns now show fire lights.
    private var flashingMode = false

    init(scanner: PortScanning,
         playerForPID: @escaping (Int32) -> Int?,
         makeSerial: @escaping () -> SerialPortWriting,
         queue: DispatchQueue,
         log: @escaping (String) -> Void) {
        self.scanner = scanner
        self.playerForPID = playerForPID
        self.makeSerial = makeSerial
        self.queue = queue
        self.log = log
    }

    /// The player display costs one fire per gun, so it only runs for a
    /// short window after startup.
    static let playerWindow: TimeInterval = 30

    /// Starts the player window. Then the guns switch to the firmware's
    /// fire-lights animation.
    /// - Parameter after: calls back once that many seconds have passed.
    func start(after: (TimeInterval, @escaping @Sendable () -> Void) -> Void) {
        after(Self.playerWindow) { self.enterFlashingMode() }
    }

    // MARK: - Events (any thread)

    func gunAttached(_ gun: GunAttachEvent) {
        queue.async { [self] in
            guard !self.attached.contains(where: {
                $0.pid == gun.pid && $0.locationID == gun.locationID
            }) else { return }
            self.attached.append(gun)
            self.reconcile()
        }
    }

    func gunDetached(_ gun: GunDetachEvent) {
        queue.async { [self] in
            self.attached.removeAll { $0.pid == gun.pid && $0.locationID == gun.locationID }
            self.reconcile()
        }
    }

    func triggerPulled(_ pull: GunTriggerEvent) {
        queue.async { [self] in
            guard !self.isSuspended else { return }
            // Route by the device the pull came from, never by player
            // number: a stale player assignment must not make gun 1's
            // trigger fire gun 2's recoil.
            guard let gun = self.attached.first(where: { $0.id == pull.id }),
                  let port = self.openPorts.values.first(where: { $0.gunID == gun.id }) else { return }
            // Fire-lights mode: the firmware animates the LEDs on the pull
            // by itself; a serial write would only add a recoil.
            guard !self.flashingMode else { return }
            self.fire(port)
        }
    }

    /// Closes every port (leaving guns in self-control) until every owner
    /// has resumed. Called when a game or calibration is about to own the
    /// serial ports. `reason` identifies the owner: suspending twice for
    /// the same reason is one hold, and `resume(for:)` with that reason
    /// releases it.
    func suspend(for reason: String) {
        queue.async { [self] in
            let wasSuspended = self.isSuspended
            guard self.suspendReasons.insert(reason).inserted else { return }
            guard !wasSuspended else {
                self.log("GunLED: also suspended (\(reason))")
                return
            }
            self.closeAll()
            self.log("GunLED: suspended (\(reason))")
        }
    }

    /// Releases one owner's hold. The ports reopen only when no other
    /// owner still holds them; releasing a reason that holds nothing is
    /// a no-op.
    func resume(for reason: String) {
        queue.async { [self] in
            guard self.suspendReasons.remove(reason) != nil else { return }
            guard !self.isSuspended else {
                self.log("GunLED: \(reason) done, still suspended (\(self.suspendReasons.sorted().joined(separator: ", ")))")
                return
            }
            self.log("GunLED: resumed")
            self.reconcile()
        }
    }

    /// Releases EVERY owner's hold and reopens the ports. Prefer
    /// `resume(for:)`: this overload cannot tell owners apart, so one
    /// owner finishing reopens the ports under any other still active.
    func resume() {
        queue.async { [self] in
            guard self.isSuspended else { return }
            self.suspendReasons.removeAll()
            self.log("GunLED: resumed")
            self.reconcile()
        }
    }

    /// App teardown: leave every gun in self-control mode.
    func shutdown() {
        queue.async { [self] in
            self.attached = []
            self.suspendReasons.insert("shutdown")
            self.closeAll()
        }
    }

    /// Player window elapsed: hand the LEDs back to the firmware (ZR), so
    /// trigger pulls play the fire-lights animation with no serial writes
    /// and no recoil. Internal for tests; the startup timer calls it.
    func enterFlashingMode() {
        queue.async { [self] in
            let wasFlashing = self.flashingMode
            // Marked even while suspended, so a later resume opens into it.
            self.flashingMode = true
            guard !wasFlashing, !self.isSuspended else { return }
            for port in self.openPorts.values {
                do {
                    try port.serial.write(RS3Command.ledAuto.bytes)
                } catch {
                    self.log("GunLED: ZR on \(port.path) failed: \(error.localizedDescription)")
                }
            }
            self.log("GunLED: fire-lights mode on")
        }
    }

    // MARK: - Reconciliation (queue)

    /// Re-scans serial ports and makes the open set match the attached
    /// guns: ports whose gun vanished are closed, new matches are opened
    /// and set to show their player number.
    private func reconcile() {
        guard !isSuspended else { return }
        let ports = scanner.scan(vendorID: RS3ReaperDriver.vendorID,
                                 productIDs: Set(GunModel.rs3ReaperPIDs.map(Int.init)))

        // Player per port, by the rule RecoilService uses for game
        // sessions: the persisted per-PID assignment wins, the rest fill
        // the remaining players in scan order.
        let players = PlayerSlotAssigner.assign(
            identifiedPlayers: ports.map { playerForPID(Int32($0.productID)) }
        )
        var playerByPath: [String: Int] = [:]
        for (port, player) in zip(ports, players) {
            playerByPath[port.path] = player
        }

        var wanted: [String: (player: Int, gunID: UInt64)] = [:]
        var claimedPaths = Set<String>()
        for gun in attached {
            guard let port = match(gun, from: ports, claimed: claimedPaths, playerByPath: playerByPath) else { continue }
            claimedPaths.insert(port.path)
            wanted[port.path] = (playerByPath[port.path] ?? gun.player ?? 1, gun.id)
        }

        // Close stale ports first so a player swap never holds two opens.
        for (path, port) in openPorts where wanted[path] == nil {
            openPorts.removeValue(forKey: path)
            close(port)
        }
        for (path, entry) in wanted {
            guard openPorts[path] == nil else { continue }
            open(path: path, player: entry.player, gunID: entry.gunID)
        }
    }

    /// Matches a serial port to an attached gun: USB location first (the
    /// strongest identity), then product id, then player number (the path
    /// virtual-HID mode takes, where the HID event carries the virtual
    /// device's PID and the physical port matches by player).
    private func match(_ gun: GunAttachEvent,
                       from ports: [SerialPortInfo],
                       claimed: Set<String>,
                       playerByPath: [String: Int]) -> SerialPortInfo? {
        func free(_ predicate: (SerialPortInfo) -> Bool) -> SerialPortInfo? {
            ports.first { !claimed.contains($0.path) && predicate($0) }
        }
        if let location = gun.locationID {
            if let port = free({ $0.locationID == Int(location) }) { return port }
        }
        if let port = free({ Int32($0.productID) == gun.pid }) { return port }
        // Virtual-HID mode: the virtual device's pid and location carry no
        // physical identity, and the player store can disagree with the
        // dext's fixed slot map. Match the virtual slot to the port whose
        // PRODUCT pid implies the same player (0x5750 -> slot 1), so a
        // stale store can never cross-wire the two guns.
        if let slot = GunModel.virtualSlot(pid: gun.pid),
           let port = free({ GunModel.productPlayer(pid: Int32($0.productID)) == slot }) {
            return port
        }
        if let player = player(forPID: gun.pid, fallbackPlayer: gun.player),
           let port = free({ playerByPath[$0.path] == player }) { return port }
        return nil
    }

    /// Player number for a gun: the event's own player (classifier/daemon),
    /// the virtual slot for virtual devices, the persisted assignment, then
    /// the gun's position in attach order.
    private func player(forPID pid: Int32, fallbackPlayer: Int?) -> Int? {
        if let player = fallbackPlayer { return player }
        if let slot = GunModel.virtualSlot(pid: pid) { return slot }
        if let persisted = playerForPID(pid) { return persisted }
        if let index = attached.firstIndex(where: { $0.pid == pid }) {
            return index + 1
        }
        return nil
    }

    // MARK: - Serial (queue)

    private func open(path: String, player: Int, gunID: UInt64) {
        let serial = makeSerial()
        do {
            try serial.open(path: path, baud: RS3ReaperDriver.serialBaudRate)
            try serial.write(RS3Command.enterExternalControl.bytes)
            if flashingMode {
                // Late attach: no player display (that would fire the gun);
                // straight to the firmware's fire lights.
                try serial.write(RS3Command.ledAuto.bytes)
                log("GunLED: \(path) opened, fire-lights mode")
            } else {
                // Startup window: one fire shows the player number; the
                // window timer switches this gun to ZR afterwards.
                try serial.write(Self.playerDisplayCommand(player))
                log("GunLED: \(path) shows player \(player) (Z\(player))")
            }
            openPorts[path] = OpenPort(path: path, serial: serial, player: player, gunID: gunID)
        } catch {
            serial.close()
            log("GunLED: could not open \(path): \(error.localizedDescription)")
        }
    }

    private func fire(_ port: OpenPort) {
        do {
            try port.serial.write(Self.playerDisplayCommand(port.player))
        } catch {
            log("GunLED: fire on \(port.path) failed: \(error.localizedDescription)")
        }
    }

    private func closeAll() {
        for port in openPorts.values {
            close(port)
        }
        openPorts.removeAll()
    }

    /// Hands the gun back to self-control (best effort: a failed write is
    /// logged and the port still closes) and closes the port.
    private func close(_ port: OpenPort) {
        do {
            try port.serial.write(RS3Command.exitExternalControl.bytes)
        } catch {
            log("GunLED: leaving external control on \(port.path) failed: \(error.localizedDescription)")
        }
        port.serial.close()
        log("GunLED: closed \(port.path)")
    }

    /// "Z1"..."Z5" fire once and light that many LEDs; the count doubles as
    /// the player indicator (P1 = 1 lit, P2 = 2 lit). RS3Command clamps.
    private static func playerDisplayCommand(_ player: Int) -> [UInt8] {
        RS3Command.recoil(bullets: player).bytes
    }
}
