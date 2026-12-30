package com.omniemu.android.stream

import android.media.MediaCodec
import android.media.MediaCodecInfo.CodecCapabilities
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/** Shows compressed frames on a surface, each as soon as it can. */
interface VideoDecoder {
    /** Frames that are not shown yet. */
    val queued: Int

    /** False when there was no room for the frame. Throws [IllegalStateException] when the decoder broke. */
    fun submit(data: ByteArray, size: Int): Boolean
    fun close()
}

fun interface VideoDecoderFactory {
    /** Throws [IOException], [IllegalStateException] or [IllegalArgumentException] when the device cannot do it. */
    fun open(format: VideoFormat, surface: Surface): VideoDecoder
}

class MediaCodecDecoder(format: VideoFormat, surface: Surface) : VideoDecoder {
    private val waiting = AtomicInteger()
    private val codec = MediaCodec.createDecoderByType(format.codec.mime)

    @Volatile
    private var isRunning = true

    init {
        try {
            codec.configure(mediaFormat(format), surface, null, 0)
            codec.start()
        } catch (e: RuntimeException) {
            codec.release()
            throw e
        }
    }

    private val output = thread(name = "Frames", priority = Thread.MAX_PRIORITY) { showFrames() }

    override val queued get() = waiting.get()

    override fun submit(data: ByteArray, size: Int): Boolean {
        val index = codec.dequeueInputBuffer(INPUT_WAIT_US)
        if (index < 0) return false
        val buffer = codec.getInputBuffer(index) ?: return false
        check(size <= buffer.capacity()) { "a frame of $size bytes" }
        buffer.clear()
        buffer.put(data, 0, size)
        waiting.incrementAndGet()
        codec.queueInputBuffer(index, 0, size, System.nanoTime() / 1000, 0)
        return true
    }

    override fun close() {
        isRunning = false
        output.join()
        try {
            codec.stop()
        } catch (e: IllegalStateException) {
            Log.w(TAG, "The decoder had stopped", e)
        } finally {
            codec.release()
        }
    }

    private fun showFrames() {
        val info = MediaCodec.BufferInfo()
        try {
            while (isRunning) {
                val index = codec.dequeueOutputBuffer(info, OUTPUT_WAIT_US)
                if (index < 0) continue
                codec.releaseOutputBuffer(index, true)
                waiting.decrementAndGet()
            }
        } catch (e: IllegalStateException) {
            Log.w(TAG, "No more frames", e) // the next one submitted fails too
        }
    }

    private fun mediaFormat(format: VideoFormat) = MediaFormat.createVideoFormat(format.codec.mime, format.width, format.height).apply {
        setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, LARGEST_FRAME)
        setInteger(MediaFormat.KEY_PRIORITY, 0) // as fast as frames come
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            codec.codecInfo.getCapabilitiesForType(format.codec.mime).isFeatureSupported(CodecCapabilities.FEATURE_LowLatency)
        ) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
    }

    private companion object {
        const val TAG = "OmniEmu"
        const val INPUT_WAIT_US = 5_000L
        const val OUTPUT_WAIT_US = 10_000L
        const val LARGEST_FRAME = 2048 * Packet.PAYLOAD
    }
}
