import PlayerControl

/// What the user wants consoles with a microphone or a camera to use.
enum CaptureChoice: Codable, Equatable, Sendable {
    case automatic
    case device(ConnectedCaptureDevice)
    /// The console has to do without: a button blows into its microphone
    /// instead, and its camera is unplugged.
    case nothing

    /// Nil when no device is needed.
    var source: CaptureSource? {
        switch self {
        case .automatic: .automatic
        case .device(let device): .device(id: device.id)
        case .nothing: nil
        }
    }

    /// The input that blows (`ConsoleInputCatalog`).
    static let blowInputID = "microphone"
}

/// How a console's core is told to use a real microphone or camera.
struct CaptureSupport: Equatable, Sendable {
    var kind: CaptureKind
    /// Set when there is one, in place of the console's usual options.
    var options: [String: String]
}
