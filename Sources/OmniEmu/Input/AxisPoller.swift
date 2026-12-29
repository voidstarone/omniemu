import Foundation
import IOKit.hid

/// Polls `IOHIDDeviceGetValue` on a dedicated queue. HIDDriverKit never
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
/// a tick still inside `IOHIDDeviceGetValue` would race that close.
final class AxisPoller {
    private struct Target {
        let id: UInt64
        let device: IOHIDDevice
        let xElement: IOHIDElement?
        let yElement: IOHIDElement?
    }

    private let queue = DispatchQueue(label: "com.tlee.OmniEmu.axisPoll", qos: .userInteractive)
    /// Marks the poll queue, so a removal made from a tick itself does
    /// not wait on its own queue.
    private let queueKey = DispatchSpecificKey<Bool>()
    private let lock = NSLock()
    private var targets: [UInt64: Target] = [:]
    private var timer: DispatchSourceTimer?
    private let rateHz: Double
    private let onSamples: @MainActor ([UInt64: (x: Int?, y: Int?)]) -> Void

    init(rateHz: Double, onSamples: @escaping @MainActor ([UInt64: (x: Int?, y: Int?)]) -> Void) {
        self.rateHz = rateHz
        self.onSamples = onSamples
        queue.setSpecific(key: queueKey, value: true)
    }

    func start() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / rateHz, leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        self.timer = timer
    }

    /// Stops polling. On return no tick is running and none will start,
    /// so the caller may close every registered device.
    func stop() {
        timer?.cancel()
        timer = nil
        lock.lock()
        targets.removeAll()
        lock.unlock()
        waitForInFlightTick()
    }

    func register(id: UInt64, device: IOHIDDevice, xElement: IOHIDElement?, yElement: IOHIDElement?) {
        lock.lock()
        targets[id] = Target(id: id, device: device, xElement: xElement, yElement: yElement)
        lock.unlock()
    }

    /// Drops a poll target. On return no tick is reading the device and
    /// no later tick will, so the caller may close it.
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

    private func tick() {
        lock.lock()
        let targets = Array(self.targets.values)
        lock.unlock()
        guard !targets.isEmpty else { return }
        var samples: [UInt64: (x: Int?, y: Int?)] = [:]
        samples.reserveCapacity(targets.count)
        for target in targets {
            samples[target.id] = (readRaw(device: target.device, element: target.xElement),
                                  readRaw(device: target.device, element: target.yElement))
        }
        Task { @MainActor [onSamples] in
            onSamples(samples)
        }
    }

    private func readRaw(device: IOHIDDevice, element: IOHIDElement?) -> Int? {
        guard let element else { return nil }
        let pointer = UnsafeMutablePointer<Unmanaged<IOHIDValue>>.allocate(capacity: 1)
        defer { pointer.deallocate() }
        guard IOHIDDeviceGetValue(device, element, pointer) == kIOReturnSuccess else { return nil }
        return IOHIDValueGetIntegerValue(pointer.pointee.takeUnretainedValue())
    }
}
