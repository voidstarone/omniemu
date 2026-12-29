import Darwin

/// Finds a TCP port nothing on this Mac uses.
public protocol PortFinding {
    func freePort() -> UInt16?
}

public struct PortFinderImpl: PortFinding {
    public init() {}

    /// The system picks one for a socket that is closed again right away.
    public func freePort() -> UInt16? {
        let socket = socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { return nil }
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let found = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && getsockname(socket, $0, &length) == 0
            }
        }
        return found ? UInt16(bigEndian: address.sin_port) : nil
    }
}
