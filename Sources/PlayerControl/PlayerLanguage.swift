/// Has the player shown in OmniEmu's language, which the user can set for
/// OmniEmu alone. macOS itself reads the option, from any app's command line.
public enum PlayerLanguage {
    public static let option = "-AppleLanguages"

    public static func arguments(_ language: String) -> [String] { [option, "(\(language))"] }
}
