import Foundation
import Network

/// Carries the TV app's questions to whoever answers them.
@MainActor
protocol TVServing: AnyObject {
    func start(answering answer: @escaping @MainActor (TVRequest) async -> TVResponse)
    func stop()
}

/// A small HTTP server for the home network.
@MainActor
final class TVServerImpl: TVServing {
    /// The TV app knows it.
    nonisolated static let port: UInt16 = 48111

    private let beacon: TVBeaconing
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "OmniEmu.TVServer")

    init(beacon: TVBeaconing) {
        self.beacon = beacon
    }

    func start(answering answer: @escaping @MainActor (TVRequest) async -> TVResponse) {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        do {
            guard let port = NWEndpoint.Port(rawValue: Self.port) else { return }
            let listener = try NWListener(using: parameters, on: port)
            listener.stateUpdateHandler = { state in
                if case .failed(let error) = state { NSLog("OmniEmu TV: %@", error.localizedDescription) }
            }
            listener.newConnectionHandler = { [queue] connection in
                connection.start(queue: queue)
                Task { await TVExchange(connection: connection).run(answer) }
            }
            listener.start(queue: queue)
            self.listener = listener
            beacon.start()
        } catch {
            NSLog("OmniEmu TV: %@", error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        beacon.stop()
    }
}

/// One question and its answer.
private struct TVExchange: Sendable {
    private static let patience = Duration.seconds(10)

    let connection: NWConnection

    func run(_ answer: @MainActor (TVRequest) async -> TVResponse) async {
        // Whoever connects and says nothing does not stay.
        let limit = Task { [connection] in
            try await Task.sleep(for: Self.patience)
            connection.cancel()
        }
        let request = await request()
        limit.cancel()
        let response = if let request { await answer(request) } else { TVResponse(status: .badRequest) }
        await send(response.data)
        connection.cancel()
    }

    private func request() async -> TVRequest? {
        guard case .hostPort(.ipv4(let address), _) = connection.endpoint else { return nil }
        var head = Data()
        while head.count < TVRequest.sizeLimit, let more = await receive() {
            head += more
            // Without the name of the interface.
            let sender = address.rawValue.map(String.init).joined(separator: ".")
            if let request = TVRequest(head: head, sender: sender) { return request }
        }
        return nil
    }

    private func receive() async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: TVRequest.sizeLimit) { data, _, _, error in
                continuation.resume(returning: error == nil && data?.isEmpty == false ? data : nil)
            }
        }
    }

    private func send(_ data: Data) async {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { _ in continuation.resume() })
        }
    }
}
