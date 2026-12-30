package com.omniemu.android.stream

/** Stereo samples between the network and the speakers. One thread writes and one reads. */
class SoundBuffer {
    private val samples = ShortArray(CAPACITY * 2)
    private var written = 0L
    private var read = 0L
    private var isPlaying = false

    /** In frames. */
    val waiting: Int @Synchronized get() = (written - read).toInt()

    @Synchronized
    fun write(packet: Packet) {
        val from = packet.payload().asShortBuffer()
        val frames = from.remaining() / 2
        if (frames > CAPACITY - (written - read)) return
        repeat(frames) {
            val at = (written++ % CAPACITY).toInt() * 2
            samples[at] = from.get()
            samples[at + 1] = from.get()
        }
    }

    /** Fills [out], with silence if there is not enough. */
    @Synchronized
    fun read(out: ShortArray) {
        val frames = out.size / 2
        if (waiting >= START) isPlaying = true
        if (waiting > MOST) read = written - START
        if (waiting < frames) isPlaying = false // fill up again first
        if (!isPlaying) return out.fill(0)
        for (i in 0 until frames) {
            val at = (read++ % CAPACITY).toInt() * 2
            out[i * 2] = samples[at]
            out[i * 2 + 1] = samples[at + 1]
        }
    }

    @Synchronized
    fun clear() {
        read = written
        isPlaying = false
    }

    companion object {
        const val RATE = 48_000
        private const val CAPACITY = 16_384

        /** Waits for this much: one game frame and some jitter. */
        const val START = RATE * 30 / 1000

        /** More than this only adds delay. */
        const val MOST = RATE * 70 / 1000
    }
}
