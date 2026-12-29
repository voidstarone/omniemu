import Foundation
import PlayerControl

extension PictureFilter {
    var title: String {
        switch self {
        case .pixels: String(localized: "Sharp Pixels")
        case .smooth: String(localized: "Smooth")
        case .scanlines: String(localized: "Scanlines")
        case .crt: "CRT"
        case .curvedCRT: String(localized: "CRT, Curved Glass")
        case .lcd: String(localized: "LCD Grid")
        case .lottes: "CRT Lottes"
        case .hyllian: "CRT Hyllian"
        case .apertureGrille: String(localized: "CRT, Aperture Grille")
        case .slotMask: String(localized: "CRT, Slot Mask with Glow")
        }
    }
}
