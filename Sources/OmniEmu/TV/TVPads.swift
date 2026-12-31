import Clocks
import Foundation
import PlayerControl

/// What a press on a pad does in the TV app.
enum TVPadPress: String, Sendable {
    case up, down, left, right, ok, back
    /// Opens and closes the menu over a game.
    case menu
}

/// Hands the presses on the Mac's pads to the TV app.
@MainActor
protocol TVPadsAnswering: AnyObject {
    /// - Parameter key: tells the TVs apart.
    /// - Returns: nil for what it does not know.
    func answer(_ request: TVRequest, from key: String) async -> [[String]]?
    func stop()
}

/// Steps of a held d-pad: one at once, more after a while.
struct TVPadSteps {
    private static let firstRepeat: TimeInterval = 0.42
    private static let nextRepeat: TimeInterval = 0.13

    private var held: TVPadPress?
    private var repeatsAt: TimeInterval = 0

    mutating func step(_ dpad: (x: Int, y: Int), at now: TimeInterval) -> TVPadPress? {
        let press: TVPadPress? = switch dpad {
        case (_, 1...): .up
        case (_, ..<0): .down
        case (1..., _): .right
        case (..<0, _): .left
        default: nil
        }
        guard press == held else {
            held = press
            repeatsAt = now + Self.firstRepeat
            return press
        }
        guard press != nil, now >= repeatsAt else { return nil }
        repeatsAt = now + Self.nextRepeat
        return press
    }
}

/// The TV app asks all the time while it is in front, and an answer waits for
/// the next press. So its questions also tell that the app is there.
@MainActor
final class TVPadsImpl: TVPadsAnswering {
    /// Shorter than the TV app waits for an answer.
    static let longestWait: TimeInterval = 2
    /// Without a question for so long, the TV app is gone.
    static let goneAfter: TimeInterval = 1.5
    private static let pause = Duration.milliseconds(8)
    /// XInput numbering, see `GamepadSource`.
    private static let buttons: [(number: Int, press: TVPadPress)] = [(1, .ok), (2, .back)]

    private struct Listener {
        /// Counts its questions.
        var turn = 0
        var isWaiting = false
    }

    private let route: PadRouteTVFollowing
    private let source: GamepadSource
    private let homeButton: HomeButtonMonitor
    /// Hears of the TV's own pads.
    private let lending: TVPadLending
    private let clock: UptimeClock
    private let sleep: @MainActor (Duration) async -> Void
    private var listeners: [String: Listener] = [:]
    /// The TV opened last has the pads.
    private var owner: String?
    private var isReading = false
    private var steps = TVPadSteps()
    private var menuPresses = 0

    init(
        route: PadRouteTVFollowing, source: GamepadSource, homeButton: HomeButtonMonitor, lending: TVPadLending,
        clock: UptimeClock, sleep: @escaping @MainActor (Duration) async -> Void
    ) {
        self.route = route
        self.source = source
        self.homeButton = homeButton
        self.lending = lending
        self.clock = clock
        self.sleep = sleep
        homeButton.onPressed = { [weak self] in self?.menuPresses += 1 }
        route.onChange = { [weak self] in self?.readIfNeeded() }
    }

    /// `GET /pads?place=<what the TV knows>&lends=<1 while it does>` waits for
    /// news; `POST /pads/tv` and `/pads/mac` move the pads. After the line
    /// "lend", the TV tells of its own pads: `POST /pads/held?state=<reports>`,
    /// in hexadecimal digits with commas between them.
    func answer(_ request: TVRequest, from key: String) async -> [[String]]? {
        switch (request.method, request.path.dropFirst().first) {
        case ("GET", nil):
            return await news(for: key, knowing: request.query["place"], lends: request.query["lends"].map { $0 == "1" })
        case ("POST", "held"):
            lending.take((request.query["state"] ?? "").split(separator: ",").compactMap(PadReport.init(hex:)), from: key)
            return lendLines
        case ("POST", let name?):
            guard let place = PadPlace(rawValue: name) else { return nil }
            if place == .tv { owner = key }
            route.move(to: place)
            return [placeLine(for: key)]
        default:
            return nil
        }
    }

    func stop() {
        listeners = [:]
        owner = nil
        route.isTVAppThere = false
        readIfNeeded()
    }

    // MARK: - The TV's questions

    private var lendLines: [[String]] { lending.isWanted ? [["lend"]] : [] }

    /// - Parameter lends: nil for a TV app that does not know of it.
    private func news(for key: String, knowing known: String?, lends: Bool?) async -> [[String]] {
        let turn = arrive(key)
        defer { leave(key, turn: turn) }
        let end = clock.now + Self.longestWait
        while listeners[key]?.turn == turn {
            let presses = owner == key ? takePresses() : []
            let line = placeLine(for: key)
            if !presses.isEmpty || line.last != known || lends == !lending.isWanted || clock.now >= end {
                return [line] + (lends == nil ? [] : lendLines) + presses.map { ["press", $0.rawValue] }
            }
            await sleep(Self.pause)
        }
        return [placeLine(for: key)] + (lends == nil ? [] : lendLines)
    }

    private func placeLine(for key: String) -> [String] {
        ["pads", (owner == key ? route.place : .mac).rawValue]
    }

    private func arrive(_ key: String) -> Int {
        if listeners[key] == nil || owner == nil { owner = key }
        var listener = listeners[key] ?? Listener()
        listener.turn += 1
        listener.isWaiting = true
        listeners[key] = listener
        route.isTVAppThere = true
        return listener.turn
    }

    private func leave(_ key: String, turn: Int) {
        guard listeners[key]?.turn == turn else { return }
        listeners[key]?.isWaiting = false
        Task { [weak self, sleep] in
            await sleep(.seconds(Self.goneAfter))
            self?.forget(key, ifStillAt: turn)
        }
    }

    private func forget(_ key: String, ifStillAt turn: Int) {
        guard let listener = listeners[key], listener.turn == turn, !listener.isWaiting else { return }
        listeners[key] = nil
        if owner == key { owner = listeners.keys.first }
        if listeners.isEmpty { route.isTVAppThere = false }
        // The place stays the same while a game goes on there.
        readIfNeeded()
    }

    // MARK: - The pads

    private func readIfNeeded() {
        let reads = route.place == .tv && route.isTVAppThere
        guard reads != isReading else { return }
        isReading = reads
        if reads {
            // First, as it lets pads be read behind other apps.
            homeButton.start()
            source.start()
            // What was pressed for the Mac is not for the TV.
            _ = source.pollButtonPresses()
            steps = TVPadSteps()
            menuPresses = 0
        } else {
            source.stop()
            homeButton.stop()
        }
    }

    private func takePresses() -> [TVPadPress] {
        readIfNeeded()
        guard isReading else { return [] }
        let pressed = source.pollButtonPresses()
        var presses = Self.buttons.filter { pressed.contains($0.number) }.map(\.press)
        if let step = steps.step(source.dpad, at: clock.now) { presses.append(step) }
        if menuPresses > 0 { presses.append(.menu) }
        menuPresses = 0
        return presses
    }
}
