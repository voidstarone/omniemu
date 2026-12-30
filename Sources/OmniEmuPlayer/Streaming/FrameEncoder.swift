import CoreMedia
import CoreVideo
import Foundation
import LibretroPlayerLib
import os
import VideoToolbox

/// A finished picture. Nobody writes to it any more once it is handed on.
struct PictureBuffer: @unchecked Sendable {
    let pixels: CVPixelBuffer
}

struct EncodedFrame: Sendable {
    let data: Data
    let isKeyFrame: Bool
    /// When the picture was drawn, in seconds of the media clock.
    let drawnAt: Double
}

/// Compresses pictures for the TV.
protocol FrameEncoding: Sendable {
    func encode(_ picture: PictureBuffer, drawnAt: Double)
    /// The next frame can be decoded without those before it.
    func requestKeyFrame()
}

/// Encodes H.264 on the Mac's media engine.
final class FrameEncoderImpl: FrameEncoding, @unchecked Sendable {
    enum SetupError: LocalizedError {
        case noEncoder(OSStatus)

        var errorDescription: String? {
            switch self {
            case .noEncoder(let status): "this Mac cannot encode video for the TV (\(status))"
            }
        }
    }

    private let session: VTCompressionSession
    private let wantsKeyFrame = OSAllocatedUnfairLock(initialState: true)
    /// Nil for a frame that could not be encoded.
    private let onFrame: @Sendable (EncodedFrame?) -> Void

    init(size: CGSize, framesPerSecond: Int, bitsPerSecond: Int, onFrame: @escaping @Sendable (EncodedFrame?) -> Void) throws {
        let specification = [
            kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true,
            kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder: true,
        ] as CFDictionary
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil, width: Int32(size.width), height: Int32(size.height), codecType: kCMVideoCodecType_H264,
            encoderSpecification: specification, imageBufferAttributes: nil, compressedDataAllocator: nil,
            outputCallback: nil, refcon: nil, compressionSessionOut: &session
        )
        guard status == noErr, let session else { throw SetupError.noEncoder(status) }
        self.session = session
        self.onFrame = onFrame
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            // The TV would hold frames back to put them in order again.
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_AverageBitRate: bitsPerSecond,
            kVTCompressionPropertyKey_ExpectedFrameRate: framesPerSecond,
            // Only when the TV asks: they are large.
            kVTCompressionPropertyKey_MaxKeyFrameInterval: Int32.max,
            kVTCompressionPropertyKey_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        for (key, value) in properties {
            let status = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
            if status != noErr { NSLog("OmniEmuPlayer: the encoder does not take %@ (%d)", key as String, status) }
        }
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    deinit { VTCompressionSessionInvalidate(session) }

    func requestKeyFrame() { wantsKeyFrame.withLock { $0 = true } }

    func encode(_ picture: PictureBuffer, drawnAt: Double) {
        let isForced = wantsKeyFrame.withLock { wants in
            defer { wants = false }
            return wants
        }
        let status = VTCompressionSessionEncodeFrame(
            session, imageBuffer: picture.pixels, presentationTimeStamp: CMTime(seconds: drawnAt, preferredTimescale: 1_000_000),
            duration: .invalid, frameProperties: isForced ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil,
            infoFlagsOut: nil
        ) { [onFrame] status, _, sample in
            onFrame(status == noErr ? sample.flatMap { Self.frame(from: $0, drawnAt: drawnAt) } : nil)
        }
        if status != noErr { onFrame(nil) }
    }

    /// With start codes instead of lengths, as decoders take it from a stream.
    private static func frame(from sample: CMSampleBuffer, drawnAt: Double) -> EncodedFrame? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyFrame = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true

        let length = CMBlockBufferGetDataLength(block)
        var units = Data(count: length)
        let copied = units.withUnsafeMutableBytes { bytes in
            bytes.baseAddress.map { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0) }
        }
        guard copied == noErr else { return nil }
        var position = 0
        while position + 4 <= length {
            let size = units[position ..< position + 4].reduce(0) { $0 << 8 | Int($1) }
            guard size > 0, position + 4 + size <= length else { return nil }
            units.replaceSubrange(position ..< position + 4, with: startCode)
            position += 4 + size
        }
        let head = isKeyFrame ? CMSampleBufferGetFormatDescription(sample).map(parameterSets) ?? Data() : Data()
        return EncodedFrame(data: head + units, isKeyFrame: isKeyFrame, drawnAt: drawnAt)
    }

    private static let startCode = Data([0, 0, 0, 1])

    private static func parameterSets(of format: CMFormatDescription) -> Data {
        var count = 0
        CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
            parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil
        )
        return (0 ..< count).reduce(into: Data()) { data, index in
            var bytes: UnsafePointer<UInt8>?
            var size = 0
            let status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                format, parameterSetIndex: index, parameterSetPointerOut: &bytes, parameterSetSizeOut: &size,
                parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
            )
            guard status == noErr, let bytes else { return }
            data.append(startCode)
            data.append(bytes, count: size)
        }
    }
}
