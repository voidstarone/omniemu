import Foundation

/// Several readers of pads as one.
@MainActor
final class JoinedPadPressMonitorImpl: PadPressMonitor {
    var onChange: ((PadState) -> Void)?
    private let monitors: [PadPressMonitor]
    private var states: [PadState]

    init(_ monitors: [PadPressMonitor]) {
        self.monitors = monitors
        states = monitors.map { _ in PadState() }
        for (index, monitor) in monitors.enumerated() {
            monitor.onChange = { [weak self] in self?.take($0, from: index) }
        }
    }

    func start() { monitors.forEach { $0.start() } }

    func stop() {
        monitors.forEach { $0.stop() }
        states = monitors.map { _ in PadState() }
    }

    private func take(_ state: PadState, from index: Int) {
        states[index] = state
        onChange?(PadState(pressed: states.reduce(into: [:]) { $0.merge($1.pressed) { $0.union($1) } }))
    }
}

/// Several watchers of devices as one.
@MainActor
final class JoinedConnectionObserverImpl: JoystickConnectionObserver {
    var onChange: (() -> Void)?
    private let observers: [JoystickConnectionObserver]

    init(_ observers: [JoystickConnectionObserver]) {
        self.observers = observers
        for observer in observers { observer.onChange = { [weak self] in self?.onChange?() } }
    }

    func start() { observers.forEach { $0.start() } }
    func stop() { observers.forEach { $0.stop() } }
}
