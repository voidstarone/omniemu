import CLibretro
import Foundation
import os

/// A picture of the room.
public struct CameraPicture: Equatable, Sendable {
    public let width: Int
    public let height: Int
    /// XRGB8888, row by row without gaps.
    public let pixels: [UInt32]

    /// Nil unless there is a pixel for every place.
    public init?(width: Int, height: Int, pixels: [UInt32]) {
        guard width > 0, height > 0, pixels.count == width * height else { return nil }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Consoles' cameras see no more than 480 rows. In the camera's own
    /// shape, as any other would be squeezed; cameras want even numbers.
    public static func sizeToAskFor(cameraWidth: Int, height: Int) -> (width: Int, height: Int) {
        let rows = min(480, height)
        return (cameraWidth * rows / max(height, 1) & ~1, rows & ~1)
    }

    /// The middle of a picture, in the shape consoles' cameras have.
    /// - Parameter bytesPerRow: of `bytes`, which hold XRGB8888.
    public init?(croppingToFourByThree bytes: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) {
        guard width > 0, height > 0, bytesPerRow >= width * 4, bytes.count >= bytesPerRow * (height - 1) + width * 4 else { return nil }
        let newWidth = max(min(width, height * 4 / 3), 1), newHeight = max(min(height, width * 3 / 4), 1)
        let left = (width - newWidth) / 2, top = (height - newHeight) / 2
        let pixels = [UInt32](unsafeUninitializedCapacity: newWidth * newHeight) { buffer, count in
            for row in 0 ..< newHeight {
                let source = bytes[((top + row) * bytesPerRow + left * 4)...].prefix(newWidth * 4)
                UnsafeMutableRawBufferPointer(rebasing: UnsafeMutableRawBufferPointer(buffer)[(row * newWidth * 4)...])
                    .copyMemory(from: UnsafeRawBufferPointer(rebasing: source))
            }
            count = newWidth * newHeight
        }
        self.init(width: newWidth, height: newHeight, pixels: pixels)
    }
}

/// A camera games can look through.
public protocol CameraLooking: AnyObject {
    /// Neither waits for the camera.
    func start()
    func stop()
    /// The latest picture; nil when there is none since the last call.
    func takePicture() -> CameraPicture?
}

/// Holds the newest picture until the game takes it.
final class LatestPicture: Sendable {
    private struct State {
        var isOpen = false
        var picture: CameraPicture?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func open() { state.withLock { $0.isOpen = true } }
    /// A picture that comes after this is not kept for the next time.
    func close() { state.withLock { $0 = State() } }
    func put(_ picture: CameraPicture) { state.withLock { if $0.isOpen { $0.picture = picture } } }

    func take() -> CameraPicture? {
        state.withLock { state in
            defer { state.picture = nil }
            return state.picture
        }
    }
}

/// The camera as the core sees it. It runs only while the game looks.
final class CoreCamera {
    private let source: CameraLooking
    private var receive: retro_camera_frame_raw_framebuffer_t?
    private var isOn = false

    init(source: CameraLooking) { self.source = source }

    /// False for a core that wants pictures in another form.
    func connect(to request: UnsafeMutablePointer<retro_camera_callback>) -> Bool {
        guard request.pointee.caps & 1 << UInt64(RETRO_CAMERA_BUFFER_RAW_FRAMEBUFFER.rawValue) != 0,
              let receive = request.pointee.frame_raw_framebuffer else { return false }
        self.receive = receive
        request.pointee.start = startCameraCallback
        request.pointee.stop = stopCameraCallback
        return true
    }

    func start() {
        guard !isOn else { return }
        isOn = true
        source.start()
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        source.stop()
    }

    /// Hands the core what the camera saw since the last frame.
    func deliver() {
        guard isOn, let receive, let picture = source.takePicture() else { return }
        receive(picture.pixels, UInt32(picture.width), UInt32(picture.height), picture.width * 4)
    }
}

/// What a console may hear and see of the room; nil lets it do without.
public struct RoomSenses {
    var microphone: MicrophoneReading?
    var camera: CameraLooking?

    public init(microphone: MicrophoneReading? = nil, camera: CameraLooking? = nil) {
        self.microphone = microphone
        self.camera = camera
    }
}
