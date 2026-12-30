import Foundation

/// Lets the TV app find this Mac.
@MainActor
protocol TVBeaconing: AnyObject {
    func start()
    func stop()
}

/// Answers the TV app's call to everyone on the network. Network.framework
/// does not take calls to everyone.
@MainActor
final class TVBeaconImpl: TVBeaconing {
    nonisolated static let port: UInt16 = 48112
    private nonisolated static let question = Data("OmniEmu?".utf8)

    private let answer: Data
    private let port: UInt16
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "OmniEmu.TVBeacon")

    init(mac: TVMac, port: UInt16 = TVBeaconImpl.port) {
        self.port = port
        answer = Data(mac.announcement.utf8)
    }

    func start() {
        guard source == nil else { return }
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        guard descriptor >= 0 else { return }
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        var here = sockaddr_in()
        here.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        here.sin_family = sa_family_t(AF_INET)
        here.sin_port = port.bigEndian
        let bound = withUnsafePointer(to: &here) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else {
            NSLog("OmniEmu TV: cannot listen for TVs: %@", String(cString: strerror(errno)))
            close(descriptor)
            return
        }
        source = Self.watch(descriptor, on: queue, answering: answer)
    }

    /// Apart from the main actor, or the handlers would belong to it.
    private nonisolated static func watch(_ descriptor: Int32, on queue: DispatchQueue, answering answer: Data) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { reply(with: answer, on: descriptor) }
        source.setCancelHandler { close(descriptor) }
        source.activate()
        return source
    }

    func stop() {
        source?.cancel()
        source = nil
    }

    private nonisolated static func reply(with answer: Data, on descriptor: Int32) {
        var bytes = [UInt8](repeating: 0, count: 64)
        var sender = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        withUnsafeMutablePointer(to: &sender) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                let size = recvfrom(descriptor, &bytes, bytes.count, 0, address, &length)
                guard size > 0, Data(bytes.prefix(size)) == question else { return }
                _ = answer.withUnsafeBytes { sendto(descriptor, $0.baseAddress, $0.count, 0, address, length) }
            }
        }
    }
}
