import Foundation

/// What a saved config leaves out because it depends on where Mamer runs:
/// decoding fills it in from here. Whoever decodes a config puts one into
/// the decoder's `userInfo`.
struct ConfigSurroundings: Sendable {
    /// Stand in for paths the config does not name.
    let paths: AppPaths
    /// The running Mamer, which some emulators ship inside.
    let application: URL

    private static let key = CodingUserInfoKey(rawValue: "com.tlee.Mamer.configSurroundings")!

    var userInfo: [CodingUserInfoKey: any Sendable] { [Self.key: self] }

    static func of(_ decoder: Decoder) throws -> ConfigSurroundings {
        guard let surroundings = decoder.userInfo[key] as? ConfigSurroundings else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "The decoder was not told where Mamer runs."
            ))
        }
        return surroundings
    }
}
