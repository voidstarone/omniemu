/// Games a core does not open by themselves, by what is made for it to open.
public enum LaunchFileKind: String, CaseIterable, Sendable {
    public static let option = "--launch-files"

    /// A DOS game, zipped or in a folder, as the computer's hard disk.
    case dosDrive = "dos-drive"
}
