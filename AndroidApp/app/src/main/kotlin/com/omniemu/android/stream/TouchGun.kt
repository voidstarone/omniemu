package com.omniemu.android.stream

import java.util.concurrent.ConcurrentLinkedQueue

/** GunButtonLayout in OmniEmu names them. */
enum class GunButton(val bit: Int) {
    TRIGGER(0),

    /** At the bottom of the stock: a shot off the screen. */
    MAGAZINE(2),

    /** Start, in every game. */
    FRONT_BARREL(3),
}

/**
 * The finger as a light gun: the screen is touched where the gun would aim. Makes the reports of the gun driver OmniEmu
 * has on the Mac. Touched on one thread, sent on another.
 */
class TouchGun {
    private var x = 0
    private var y = 0
    private var buttons = 0
    private val presses = ConcurrentLinkedQueue<ByteArray>()

    /** The menu has the finger; what is held is let go. */
    @get:Synchronized
    @set:Synchronized
    var isShut = false
        set(value) {
            field = value
            if (value) buttons = 0
            presses += makeReport()
        }

    /** From 0 to 1 across the picture. */
    @Synchronized
    fun aim(x: Float, y: Float) {
        // The very corner means that the gun sees no screen.
        this.x = (x * AXIS_MAXIMUM).toInt().coerceIn(1, AXIS_MAXIMUM)
        this.y = (y * AXIS_MAXIMUM).toInt().coerceIn(1, AXIS_MAXIMUM)
    }

    @Synchronized
    fun press(button: GunButton, isDown: Boolean) {
        val bit = 1 shl button.bit
        buttons = if (isDown && !isShut) buttons or bit else buttons and bit.inv()
        presses += makeReport()
    }

    /** One for every button that went down or up since, so that none is too short to be seen. */
    fun nextPress(): ByteArray? = presses.poll()

    @Synchronized
    fun report(): ByteArray = makeReport()

    private fun makeReport() = ByteArray(REPORT_SIZE).also {
        it[0] = 1
        it[1] = x.toByte()
        it[2] = (x shr 8).toByte()
        it[3] = y.toByte()
        it[4] = (y shr 8).toByte()
        it[9] = buttons.toByte()
        it[10] = (buttons shr 8).toByte()
    }

    companion object {
        const val AXIS_MAXIMUM = 4095
        private const val REPORT_SIZE = 11
    }
}
