import Foundation

/// Other people's work that is part of OmniEmu itself, unlike the cores,
/// which it downloads. Their license texts ship with the app.
struct BuiltInSoftware: Equatable {
    let name: String
    /// What OmniEmu has of it.
    let purpose: String
    let credit: SoftwareCredit

    static let all = [
        BuiltInSoftware(
            name: "CRT Hyllian",
            purpose: String(localized: "One of the picture filters"),
            credit: SoftwareCredit(
                authors: ["Hyllian"], license: "MIT", website: "https://github.com/libretro/slang-shaders"
            )
        ),
        BuiltInSoftware(
            name: "MoltenVK",
            purpose: String(localized: "Lets PlayStation 3 games draw on the Mac"),
            credit: SoftwareCredit(
                authors: ["The Brenwill Workshop Ltd.", "Khronos Group"],
                license: "Apache-2.0", website: "https://github.com/KhronosGroup/MoltenVK"
            )
        ),
        BuiltInSoftware(
            name: "OpenEmu",
            purpose: String(localized: "The model for OmniEmu's Controls settings and setup assistant"),
            credit: SoftwareCredit(authors: ["OpenEmu Team"], license: "BSD-3-Clause", website: "https://openemu.org")
        ),
        BuiltInSoftware(
            name: "Sparkle",
            purpose: String(localized: "Installs new versions of OmniEmu"),
            credit: SoftwareCredit(authors: ["Sparkle Project"], license: "MIT", website: "https://sparkle-project.org")
        ),
    ]
}
