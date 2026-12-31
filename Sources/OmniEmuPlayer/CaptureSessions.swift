import AVFoundation
import LibretroPlayerLib
import PlayerControl

enum CaptureError: LocalizedError {
    case unavailable

    var errorDescription: String? { "it is not there or cannot be used" }
}

extension AVCaptureSession {
    /// Runs until it is stopped.
    fileprivate convenience init(running device: ConnectedCaptureDevice, into output: AVCaptureOutput, prepare: (AVCaptureDevice) -> Void) throws {
        guard let device = AVCaptureDevice(uniqueID: device.id) else { throw CaptureError.unavailable }
        let input = try AVCaptureDeviceInput(device: device)
        self.init()
        guard canAddInput(input), canAddOutput(output) else { throw CaptureError.unavailable }
        addInput(input)
        addOutput(output)
        prepare(device)
        startRunning()
    }
}

/// A camera of the Mac, by way of AVFoundation.
final class CameraSessionImpl: NSObject, CaptureSession, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session: AVCaptureSession
    private let onPicture: @Sendable (CameraPicture) -> Void

    init(device: ConnectedCaptureDevice, queue: DispatchQueue, onPicture: @escaping @Sendable (CameraPicture) -> Void) throws {
        self.onPicture = onPicture
        let output = AVCaptureVideoDataOutput()
        session = try AVCaptureSession(running: device, into: output) { device in
            let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
            let wanted = CameraPicture.sizeToAskFor(cameraWidth: Int(size.width), height: Int(size.height))
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: wanted.width, kCVPixelBufferHeightKey as String: wanted.height,
            ]
        }
        super.init()
        output.setSampleBufferDelegate(self, queue: queue)
    }

    func stop() { session.stopRunning() }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let image = sampleBuffer.imageBuffer, CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let start = CVPixelBufferGetBaseAddress(image) else { return }
        let height = CVPixelBufferGetHeight(image), bytesPerRow = CVPixelBufferGetBytesPerRow(image)
        CameraPicture(
            croppingToFourByThree: UnsafeRawBufferPointer(start: start, count: bytesPerRow * height),
            width: CVPixelBufferGetWidth(image), height: height, bytesPerRow: bytesPerRow
        ).map(onPicture)
    }
}

/// A microphone of the Mac, by way of AVFoundation.
final class MicrophoneSessionImpl: NSObject, CaptureSession, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let session: AVCaptureSession
    private let onSound: @Sendable ([Int16]) -> Void

    init(device: ConnectedCaptureDevice, rate: Int, queue: DispatchQueue, onSound: @escaping @Sendable ([Int16]) -> Void) throws {
        self.onSound = onSound
        let output = AVCaptureAudioDataOutput()
        session = try AVCaptureSession(running: device, into: output) { _ in
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
        }
        super.init()
        output.setSampleBufferDelegate(self, queue: queue)
    }

    func stop() { session.stopRunning() }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let data = sampleBuffer.dataBuffer else { return }
        var samples = [Int16](repeating: 0, count: data.dataLength / MemoryLayout<Int16>.size)
        let status = samples.withUnsafeMutableBytes { bytes in
            bytes.baseAddress.map { CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: $0) }
        }
        if status == kCMBlockBufferNoErr { onSound(samples) }
    }
}
