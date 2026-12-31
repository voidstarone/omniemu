import Foundation
import GunCalibrationLib
import HIDAccess
import IOKit.hid

/// Reports primary-trigger presses and raw aim per gun PID. Physical guns are
/// recognized through `GunModel`, so the monitor follows the same
/// classification table as the front end.
@MainActor
final class GunTriggerMonitor {
    private final class Record {
        let device: HIDDevice
        let pid: Int32
        let name: String
        var buttons: Set<UInt32> = []

        init(device: HIDDevice, pid: Int32, name: String) {
            self.device = device
            self.pid = pid
            self.name = name
        }
    }

    private static let trigger: UInt32 = 1, sideButton: UInt32 = 2

    private let access: HIDDeviceAccessing
    private var records: [Record] = []
    private var labels: [Int32: String] = [:]
    private var vendors: [Int32: Int] = [:]
    private var aim: [Int32: (x: Double, y: Double)] = [:]

    var onTrigger: ((Int32) -> Void)?
    /// Button 2 (the gun's side button) pressed.
    var onCancel: ((Int32) -> Void)?
    /// The gun's raw aim moved; normalized 0...1, top-left origin.
    var onAim: ((Int32, Double, Double) -> Void)?
    /// Fired when a gun first attaches, so the overlay can prompt for it.
    var onGunSeen: ((Int32, String) -> Void)?

    /// - Parameter access: to `HIDDeviceMatch.genericDesktop`.
    init(access: HIDDeviceAccessing) {
        self.access = access
        access.onAttach = { [weak self] in self?.addDevice($0) }
        access.onDetach = { [weak self] in self?.removeDevice($0) }
    }

    func start() {
        guard !access.isRunning else { return }
        access.start()
    }

    /// Owners must call `stop()` before releasing the monitor, so that its
    /// devices are closed.
    func stop() {
        guard access.isRunning else { return }
        access.stop()
        records.forEach { $0.device.close() }
        records.removeAll()
    }

    private func addDevice(_ device: HIDDevice) {
        let pid = Int32(truncatingIfNeeded: device.info.productID)
        // The filter is PID-only: every Generic Desktop interface of a
        // physical gun (mouse, joystick, keyboard) carries the gun's PID
        // and is opened, while virtual devices and unrelated keyboards
        // and mice are skipped. No USB-location dedupe: a composite gun
        // whose interfaces all report button 1 would raise one trigger
        // per interface (unverified on hardware).
        guard GunModel.classify(pid: pid).isPhysicalGun, !records.contains(where: { $0.device === device }) else { return }
        let name = device.info.name ?? "", record = Record(device: device, pid: pid, name: name)
        do {
            try device.open { [weak self, weak record] value in
                if let record { self?.handle(value, of: record) }
            }
        } catch {
            NSLog("OmniEmu calibrator: open failed for %@", name)
            return
        }
        records.append(record)

        let label = Self.label(forName: name, pid: pid)
        labels[pid] = label
        vendors[pid] = device.info.vendorID
        NSLog("OmniEmu calibrator: gun attached %@ (pid=%d)", name, pid)
        onGunSeen?(pid, label)
    }

    private func removeDevice(_ device: HIDDevice) {
        guard let index = records.firstIndex(where: { $0.device === device }) else { return }
        device.close()
        NSLog("OmniEmu calibrator: gun removed %@", records.remove(at: index).name)
    }

    private func handle(_ value: HIDInputValue, of record: Record) {
        let usage = value.element.usage
        switch (Int(value.element.usagePage), Int(usage)) {
        case (kHIDPage_GenericDesktop, kHIDUsage_GD_X), (kHIDPage_GenericDesktop, kHIDUsage_GD_Y):
            guard let place = value.normalized else { return }
            var point = aim[record.pid] ?? (0.5, 0.5)
            if Int(usage) == kHIDUsage_GD_X { point.x = place } else { point.y = place }
            aim[record.pid] = point
            onAim?(record.pid, point.x, point.y)
        case (kHIDPage_Button, _) where usage == Self.trigger || usage == Self.sideButton:
            guard value.value != 0 else {
                record.buttons.remove(usage)
                return
            }
            guard record.buttons.insert(usage).inserted else { return }
            if usage == Self.trigger { onTrigger?(record.pid) } else { onCancel?(record.pid) }
        default:
            break
        }
    }

    func vendorID(forPID pid: Int32) -> Int {
        vendors[pid] ?? 0
    }

    func label(forPID pid: Int32) -> String {
        labels[pid] ?? String(localized: "Gun \(String(pid))")
    }

    private static func label(forName name: String, pid: Int32) -> String {
        if let player = GunModel.productPlayer(pid: pid) {
            return String(localized: "Player \(player)")
        }
        // "3A-3H Retro Shooter 1" -> "Gun 1"; fall back to the PID.
        if let suffix = name.split(separator: " ").last, suffix.allSatisfy(\.isNumber) {
            return String(localized: "Gun \(String(suffix))")
        }
        return String(localized: "Gun \(String(pid))")
    }
}
