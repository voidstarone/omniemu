package com.omniemu.android.stream

import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The packets between OmniEmu on the Mac and this app. All numbers are little endian.
 * StreamPacket.swift in OmniEmu is the other end; change both together.
 */
class Packet(
    val session: Int,
    val type: Int,
    val isKeyFrame: Boolean = false,
    /** Of the frame. */
    val number: Int = 0,
    val part: Int = 0,
    val parts: Int = 1,
    /** Its payload is in here. */
    val data: ByteArray = NOTHING,
    val offset: Int = 0,
    val size: Int = data.size,
) {
    fun bytes(): ByteArray = ByteBuffer.allocate(HEADER + size).order(ByteOrder.LITTLE_ENDIAN)
        .putInt(MAGIC).putInt(session).put(type.toByte()).put(if (isKeyFrame) 1 else 0).putShort(0)
        .putInt(number).putShort(part.toShort()).putShort(parts.toShort()).put(data, offset, size).array()

    fun payload(): ByteBuffer = ByteBuffer.wrap(data, offset, size).slice().order(ByteOrder.LITTLE_ENDIAN)

    companion object {
        const val PORT = 48110
        const val HEADER = 20

        /** Of every part but the last. */
        const val PAYLOAD = 1200
        private const val MAGIC = 0x314D454F // "OEM1"
        private val NOTHING = ByteArray(0)

        // From the Mac.
        const val HELLO = 1
        const val VIDEO = 2
        const val SOUND = 3
        const val BYE = 4

        /** Repeated while the game looks through the camera. */
        const val CAMERA_WANTED = 5

        /** How strongly each pad shakes, by slot; repeated like the one above. */
        const val PAD_SHAKES = 6

        // From here.
        const val STATUS = 16
        const val QUIT = 17
        const val GUN = 18

        /** Part of a JPEG. */
        const val CAMERA = 19
        const val PAD = 20

        /** One picture of the camera, in packets a network takes whole. */
        fun camera(image: ByteArray, number: Int, session: Int): List<Packet> {
            val parts = (image.size + PAYLOAD - 1) / PAYLOAD
            return List(parts) {
                val offset = it * PAYLOAD
                Packet(session, CAMERA, number = number, part = it, parts = parts, data = image, offset = offset, size = minOf(PAYLOAD, image.size - offset))
            }
        }

        /** Null if it is not one. It keeps using [data]. */
        fun read(data: ByteArray, size: Int): Packet? {
            if (size !in HEADER..HEADER + PAYLOAD) return null
            val head = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
            if (head.getInt(0) != MAGIC) return null
            return Packet(
                session = head.getInt(4), type = head.get(8).toInt(), isKeyFrame = head.get(9).toInt() and 1 != 0,
                number = head.getInt(12), part = head.getShort(16).toInt() and 0xFFFF, parts = head.getShort(18).toInt() and 0xFFFF,
                data = data, offset = HEADER, size = size - HEADER,
            )
        }
    }
}

enum class VideoCodec(val number: Int, val mime: String) {
    H264(1, "video/avc"), HEVC(2, "video/hevc")
}

data class VideoFormat(val width: Int, val height: Int, val codec: VideoCodec) {
    companion object {
        private const val SIZE = 12

        /** From a hello; null if this app cannot show it. */
        fun read(hello: Packet): VideoFormat? {
            if (hello.size < SIZE) return null
            val payload = hello.payload()
            val (width, height, number) = List(3) { payload.getInt() }
            val codec = VideoCodec.entries.firstOrNull { it.number == number } ?: return null
            return if (width in 1..3840 && height in 1..2160) VideoFormat(width, height, codec) else null
        }
    }
}
