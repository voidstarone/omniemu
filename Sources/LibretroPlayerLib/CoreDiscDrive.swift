import CLibretro
import Foundation

/// The drive as a core offers it. The core knows one disc, which is replaced:
/// cores that know several would have to read them all as the game starts.
final class CoreDiscDrive: DiscDriving {
    private let drive: retro_disk_control_callback
    /// Cores that draw with the GPU may do so at any call.
    private let prepare: () -> Void
    /// Some cores tell no place while the drive is open.
    private var place: UInt32 = 0

    init(drive: retro_disk_control_callback, prepare: @escaping () -> Void) {
        self.drive = drive
        self.prepare = prepare
    }

    private var isOpen: Bool { drive.get_eject_state?() ?? false }

    func open() {
        guard !isOpen else { return }
        prepare()
        place = drive.get_image_index?() ?? 0
        _ = drive.set_eject_state?(true)
    }

    func replaceDisc(with file: URL) -> Bool {
        prepare()
        let isRead = file.path.withCString { path in
            var disc = retro_game_info()
            disc.path = path
            return drive.replace_image_index?(place, &disc) ?? false
        }
        return isRead && drive.set_image_index?(place) ?? false
    }

    func close() {
        guard isOpen else { return }
        prepare()
        _ = drive.set_eject_state?(false)
    }
}
