package com.omniemu.android.stream

import kotlinx.coroutines.flow.StateFlow

/** What a game on the Mac sees of the room. */
interface GameCamera {
    /** Whether a game may look through one. Does not switch it on. */
    val isThere: Boolean

    /** The user has to be asked first. */
    val asksUser: StateFlow<Boolean>
    fun answer(isAllowed: Boolean)

    fun start()
    fun stop()

    /** The latest picture as JPEG; null when there is none since the last call. */
    fun takeImage(): ByteArray?
}

/** A picture as cameras give it: brightness first, then colour at half the size, V before U. */
class Nv21(val width: Int, val height: Int, val bytes: ByteArray) {
    /** Turned clockwise, by a multiple of 90. */
    fun turned(degrees: Int): Nv21 {
        val turns = Math.floorMod(degrees / 90, 4)
        if (turns == 0) return this
        val out = ByteArray(bytes.size)
        val isUpright = turns == 2
        val newWidth = if (isUpright) width else height
        turn(turns, 0, width, height, 1, out)
        turn(turns, width * height, width / 2, height / 2, 2, out)
        return Nv21(newWidth, if (isUpright) height else width, out)
    }

    /** Each place of the plane at [start] has [size] bytes. */
    private fun turn(turns: Int, start: Int, wide: Int, high: Int, size: Int, out: ByteArray) {
        for (y in 0 until high) for (x in 0 until wide) {
            val to = when (turns) {
                1 -> x * high + high - 1 - y
                2 -> (high - 1 - y) * wide + wide - 1 - x
                else -> (wide - 1 - x) * high + y
            }
            for (i in 0 until size) out[start + to * size + i] = bytes[start + (y * wide + x) * size + i]
        }
    }
}
