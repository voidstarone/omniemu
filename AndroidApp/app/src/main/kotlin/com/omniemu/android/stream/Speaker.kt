package com.omniemu.android.stream

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import kotlin.concurrent.thread

interface Speaker {
    fun start(sound: SoundBuffer)
    fun stop()
}

class AudioTrackSpeaker : Speaker {
    @Volatile
    private var isRunning = false
    private var player: Thread? = null

    override fun start(sound: SoundBuffer) {
        if (player != null) return
        isRunning = true
        player = thread(name = "Sound", priority = Thread.MAX_PRIORITY) { play(sound) }
    }

    override fun stop() {
        isRunning = false
        player?.join()
        player = null
    }

    private fun play(sound: SoundBuffer) {
        val smallest = AudioTrack.getMinBufferSize(SoundBuffer.RATE, AudioFormat.CHANNEL_OUT_STEREO, AudioFormat.ENCODING_PCM_16BIT)
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build(),
            )
            .setAudioFormat(
                AudioFormat.Builder().setSampleRate(SoundBuffer.RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build(),
            )
            .setPerformanceMode(AudioTrack.PERFORMANCE_MODE_LOW_LATENCY)
            .setBufferSizeInBytes(smallest)
            .build()
        val piece = ShortArray(FRAMES_AT_ONCE * 2)
        track.play()
        while (isRunning) {
            sound.read(piece)
            if (track.write(piece, 0, piece.size) < 0) break
        }
        track.release()
    }

    private companion object {
        const val FRAMES_AT_ONCE = SoundBuffer.RATE * 5 / 1000
    }
}
