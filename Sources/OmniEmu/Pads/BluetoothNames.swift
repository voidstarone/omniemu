import Foundation

/// The names Bluetooth devices go by in System Settings, where the user can
/// change them. Apps are told a pad's model only.
protocol BluetoothNameReading: Sendable {
    /// By address, spelled as `PadReference.serial` is. Blocking, but short.
    func names() -> [String: String]
}

/// Asks the system's own report, which needs no permission to use Bluetooth.
struct BluetoothNamesImpl: BluetoothNameReading {
    private struct Report: Decodable {
        let SPBluetoothDataType: [Controller]
    }

    private struct Controller: Decodable {
        let device_connected: [[String: Device]]?
        let device_not_connected: [[String: Device]]?
    }

    private struct Device: Decodable {
        let device_address: String?
    }

    private static let timeout: TimeInterval = 5

    private let runner: ProcessRunner

    init(runner: ProcessRunner) { self.runner = runner }

    func names() -> [String: String] {
        let result = try? runner.run(ProcessRequest(
            executable: "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: Self.timeout
        ))
        guard let result, result.succeeded, let report = try? JSONDecoder().decode(Report.self, from: result.output) else {
            NSLog("OmniEmu: could not read the names of Bluetooth devices")
            return [:]
        }
        let devices = report.SPBluetoothDataType.flatMap { ($0.device_connected ?? []) + ($0.device_not_connected ?? []) }
        return Dictionary(
            devices.flatMap { $0 }.compactMap { name, device in
                PadReference.normalizedSerial(device.device_address).map { ($0, name) }
            },
            uniquingKeysWith: { first, _ in first }
        )
    }
}
