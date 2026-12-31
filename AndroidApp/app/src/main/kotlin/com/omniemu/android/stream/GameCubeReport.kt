package com.omniemu.android.stream

/** Reads what Nintendo's GameCube adapter says of its four sockets. Keeps how each pad rests, so use one per adapter. */
class GameCubeReport {
    private val rests = arrayOfNulls<IntArray>(SOCKETS)

    /** By socket, null for an empty one; null if it is another kind of report. */
    fun read(report: ByteArray, size: Int): List<PadState?>? {
        if (size < SIZE || report[0].toInt() != NUMBER) return null
        return List(SOCKETS) { socket ->
            val bytes = IntArray(SOCKET_SIZE) { report[1 + socket * SOCKET_SIZE + it].toInt() and 0xFF }
            // With a cable or without.
            if (bytes[0] and 0x30 == 0) {
                rests[socket] = null
                return@List null
            }
            val axes = bytes.copyOfRange(3, SOCKET_SIZE)
            state(bytes[1] or (bytes[2] shl 8), axes, rests[socket] ?: axes.also { rests[socket] = it })
        }
    }

    private fun state(held: Int, axes: IntArray, rest: IntArray): PadState {
        fun way(axis: Int, reach: Float) = ((axes[axis] - rest[axis]) / reach).coerceIn(-1f, 1f)
        return PadState(
            PadModel.GAMECUBE, BUTTONS.filterIndexed { bit, _ -> held shr bit and 1 != 0 }.toSet(),
            way(0, STICK_REACH), way(1, STICK_REACH), way(2, STICK_REACH), way(3, STICK_REACH),
            way(4, TRIGGER_REACH).coerceAtLeast(0f), way(5, TRIGGER_REACH).coerceAtLeast(0f),
        )
    }

    companion object {
        /** Its motors only turn or rest; weaker shakes than this leave them. */
        private const val WEAKEST_SHAKE = 32
        private const val SHAKE: Byte = 0x11

        /** @param strengths by socket, from 0 to 255 */
        fun shake(strengths: List<Int>): ByteArray =
            byteArrayOf(SHAKE) + strengths.map { if (it >= WEAKEST_SHAKE) 1.toByte() else 0 }

        const val SIZE = 37
        const val SOCKETS = 4
        private const val NUMBER = 0x21
        private const val SOCKET_SIZE = 9
        private const val STICK_REACH = 100f
        private const val TRIGGER_REACH = 180f

        /** By bit, named as the Dolphin core reads them: Z is R, and the triggers click as L2 and R2. */
        private val BUTTONS = listOf(
            PadButton.A, PadButton.B, PadButton.X, PadButton.Y, PadButton.LEFT, PadButton.RIGHT, PadButton.DOWN, PadButton.UP,
            PadButton.START, PadButton.R, PadButton.R2, PadButton.L2,
        )
    }
}
