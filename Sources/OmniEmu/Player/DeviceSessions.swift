import Foundation
import HIDAccess

/// Opens every device of one kind and passes on what each reports by itself.
@MainActor
final class DeviceSessions {
    var onAttach: ((HIDDevice) -> Void)?
    var onDetach: ((HIDDevice) -> Void)?
    var onValue: ((HIDInputValue, HIDDevice) -> Void)?

    private let access: HIDDeviceAccessing
    private let permission: InputMonitoringPermission
    private var open: [ObjectIdentifier: HIDDevice] = [:]

    /// - Parameter access: to devices of that kind. Those that are such a thing
    ///   only besides count, as some send part of their input so.
    init(access: HIDDeviceAccessing, permission: InputMonitoringPermission) {
        self.access = access
        self.permission = permission
        access.onAttach = { [weak self] in self?.attach($0) }
        access.onDetach = { [weak self] in self?.detach($0) }
    }

    /// False when macOS does not let OmniEmu read them. It asks the user then,
    /// unless they answered before.
    func start() -> Bool {
        guard !access.isRunning else { return true }
        guard permission.access == .granted else {
            permission.request()
            return false
        }
        access.start()
        return true
    }

    /// Must be called before the sessions are let go.
    func stop() {
        open.values.forEach { $0.close() }
        open = [:]
        access.stop()
    }

    private func attach(_ device: HIDDevice) {
        guard open[device.id] == nil else { return }
        do {
            try device.open { [weak self, weak device] value in
                if let device { self?.onValue?(value, device) }
            }
        } catch {
            NSLog("OmniEmu: cannot read an input device (0x%08x)", UInt32(bitPattern: error.status))
            return
        }
        open[device.id] = device
        onAttach?(device)
    }

    private func detach(_ device: HIDDevice) {
        guard open.removeValue(forKey: device.id) != nil else { return }
        device.close()
        onDetach?(device)
    }
}
