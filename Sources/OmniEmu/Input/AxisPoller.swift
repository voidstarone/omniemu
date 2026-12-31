import Foundation
import HIDAccess

/// Where a device's pointer axes are, by device; nil for an axis it lacks or
/// that does not answer.
typealias AxisSamples = [UInt64: (x: Int?, y: Int?)]

/// Asks devices again and again where their pointer axes are.
protocol AxisPolling: AnyObject {
    func start(onSamples: @escaping @MainActor (AxisSamples) -> Void)
    /// On return no device is being read and none will be, so the caller may
    /// close them all. They are forgotten.
    func stop()
    func register(id: UInt64, x: HIDElementReading?, y: HIDElementReading?)
    /// On return the device is not being read, so the caller may close it.
    func unregister(id: UInt64)
}

/// Polls on a queue of its own. HIDDriverKit never
/// delivers the virtual mice's axis elements through the runloop input
/// callback, so axes must be read; each read is a synchronous UserClient
/// round-trip into the dext, which on the main runloop makes ticks
/// irregular whenever AppKit is busy — the crosshair stutters. Reading
/// off-main keeps the main actor free for drawing, and raw samples hop
/// over in one batch per tick.
///
/// Non-isolated on purpose: it owns its device/element registry behind a
/// lock, so the main actor never blocks on HID IPC while the poller runs.
/// The one exception is removal: `unregister` and `stop` wait for an
/// in-flight tick, because the caller closes the device right after and
/// a tick still inside a read would race that close.
final class AxisPollerImpl: AxisPolling {
    private struct Target {
        let id: UInt64
        let x: HIDElementReading?
        let y: HIDElementReading?
    }

    private let queue = DispatchQueue(label: "com.tlee.OmniEmu.axisPoll", qos: .userInteractive)
    /// Marks the poll queue, so a removal made from a tick itself does
    /// not wait on its own queue.
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSLock()
    private var targets: [UInt64: Target] = [:]
    private var timer: DispatchSourceTimer?
    private let rateHz: Double

    /// 8 ms reads a fresh value of a 125 Hz gun most times.
    static let gunRateHz = 125.0

    init(rateHz: Double) {
        self.rateHz = rateHz
        queue.setSpecific(key: queueKey, value: true)
    }

    func start(onSamples: @escaping @MainActor (AxisSamples) -> Void) {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / rateHz, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.tick(onSamples)
        }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
        lock.lock()
        targets.removeAll()
        lock.unlock()
        waitForInFlightTick()
    }

    func register(id: UInt64, x: HIDElementReading?, y: HIDElementReading?) {
        lock.lock()
        targets[id] = Target(id: id, x: x, y: y)
        lock.unlock()
    }

    func unregister(id: UInt64) {
        lock.lock()
        targets.removeValue(forKey: id)
        lock.unlock()
        waitForInFlightTick()
    }

    /// Blocks until the tick running right now (if any) has finished. A
    /// tick snapshots the targets under the lock and then reads devices
    /// outside it, so removing a target alone does not stop a tick that
    /// already holds the snapshot. Ticks run serially on `queue` and
    /// never wait on the caller (samples hop to the main actor
    /// asynchronously), so an empty sync cannot deadlock; a call from the
    /// poll queue itself is already past any device read and skips it.
    private func waitForInFlightTick() {
        guard DispatchQueue.getSpecific(key: queueKey) == nil else { return }
        queue.sync {}
    }

    private func tick(_ onSamples: @escaping @MainActor (AxisSamples) -> Void) {
        lock.lock()
        let targets = Array(self.targets.values)
        lock.unlock()
        guard !targets.isEmpty else { return }
        var samples: AxisSamples = [:]
        samples.reserveCapacity(targets.count)
        for target in targets {
            samples[target.id] = (target.x?.value(), target.y?.value())
        }
        Task { @MainActor in
            onSamples(samples)
        }
    }
}
