/// The cores whose save states tell what the disc drive and the film decoder
/// are doing.
public enum DiscActivityKind: String, CaseIterable, Sendable {
    public static let option = "--disc-activity"

    case beetlePSX = "beetle-psx"
}
