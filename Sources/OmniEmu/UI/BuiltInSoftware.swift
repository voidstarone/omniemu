import Foundation

/// Other people's work that is part of OmniEmu itself, unlike the cores,
/// which it downloads. Their license texts ship with the app, or are linked
/// where the license allows that.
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
            // The title its maker gave it, which the license asks to keep.
            name: "Namco Arcade Gun",
            purpose: String(localized: "The light gun in Cabinet Mode, converted from the original 3D model"),
            credit: SoftwareCredit(
                authors: ["Martoscar"], license: "CC BY 4.0",
                website: "https://sketchfab.com/3d-models/namco-arcade-gun-15fbd5b9add94a34b5c21746e3dd32be",
                licensePage: "https://creativecommons.org/licenses/by/4.0/"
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
