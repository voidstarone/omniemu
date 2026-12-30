import PlayerControl

/// Gives the pads a game reports the names the user gave them.
@MainActor
final class PadNamingConnectionImpl: PlayerConnecting {
    private let connection: PlayerConnecting
    private let naming: PadOwnNaming
    /// As last looked up, by the name of the model.
    private var names: [String: String] = [:]
    private var lookup: Task<Void, Never>?

    init(_ connection: PlayerConnecting, naming: PadOwnNaming) {
        self.connection = connection
        self.naming = naming
    }

    func send(_ message: HostMessage) { connection.send(message) }

    func listen(_ onReport: @escaping @MainActor (PlayerReport) -> Void) {
        connection.listen { [weak self] report in
            guard let self, case .devices(let devices) = report else { return onReport(report) }
            onReport(.devices(named(devices)))
            // A newer report makes the older one's answer worthless.
            lookup?.cancel()
            lookup = Task { [weak self, naming] in
                let names = await Task.detached { naming.ownNames() }.value
                guard let self, !Task.isCancelled, names != self.names else { return }
                self.names = names
                onReport(.devices(named(devices)))
            }
        }
    }

    private func named(_ devices: PlayerDevices) -> PlayerDevices {
        var devices = devices
        for index in devices.gamepads.indices {
            if let name = names[devices.gamepads[index].name] { devices.gamepads[index].name = name }
        }
        return devices
    }
}
