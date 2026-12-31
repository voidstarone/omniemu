package com.omniemu.android.stream

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** StreamedPad.swift in OmniEmu lists them in this order. */
enum class PadModel { STANDARD, DUALSHOCK4, DUALSENSE, GAMECUBE }

/** By place, in libretro's order: B is the lowest of the four, A the right one. */
enum class PadButton { B, Y, SELECT, START, UP, DOWN, LEFT, RIGHT, A, X, L, R, L2, R2, L3, R3 }

/** What a gamepad does. Sticks go from -1 to 1, right and up being positive; triggers from 0 to 1. */
data class PadState(
    val model: PadModel = PadModel.STANDARD,
    val buttons: Set<PadButton> = emptySet(),
    val leftX: Float = 0f, val leftY: Float = 0f,
    val rightX: Float = 0f, val rightY: Float = 0f,
    val leftTrigger: Float = 0f, val rightTrigger: Float = 0f,
) {
    /** @param slot counted from 1 */
    fun report(slot: Int): ByteArray = ByteBuffer.allocate(REPORT_SIZE).order(ByteOrder.LITTLE_ENDIAN)
        .put(slot.toByte()).put(model.ordinal.toByte())
        .putShort(buttons.sumOf { 1 shl it.ordinal }.toShort())
        .putShort(axis(leftX)).putShort(axis(leftY)).putShort(axis(rightX)).putShort(axis(rightY))
        .put(trigger(leftTrigger)).put(trigger(rightTrigger)).array()

    private fun axis(value: Float) = (value.coerceIn(-1f, 1f) * Short.MAX_VALUE).toInt().toShort()
    private fun trigger(value: Float) = (value.coerceIn(0f, 1f) * 255).toInt().toByte()

    companion object { const val REPORT_SIZE = 14 }
}

/** Where those who read gamepads put what they do. */
interface PadBoard {
    /** @param owner tells the pad apart; it gets a slot the first time */
    fun put(owner: String, state: PadState)
    fun remove(owner: String)
}

/** Where the stream takes from what is sent to the Mac. */
interface PadReports {
    /** The menu has the pads; they reach the game again once all buttons are let go. */
    var isShut: Boolean

    /** One for every change, so that no press is too short to be seen. */
    fun nextChange(): ByteArray?

    /** All of them as they are. */
    fun all(): List<ByteArray>
}

/** Where the stream puts what the game does to the pads' motors. */
interface PadShaking {
    /** @param strengths by slot, from 0 to 255 */
    fun shake(strengths: List<Int>)
    fun rest()
}

/** Where those who reach the motors learn what to do. */
interface PadShakes {
    /** By owner, from 1 to 255; those that rest are left out. */
    val shakes: StateFlow<Map<String, Int>>
}

/** The gamepads connected to this device, however they are. Used from several threads. */
class Pads : PadBoard, PadReports, PadShaking, PadShakes {
    private class Slot(val owner: String) {
        var state = PadState()
        var waitsForRelease = false
    }

    private val slots = arrayOfNulls<Slot>(SLOTS)
    private val changes = ArrayDeque<ByteArray>()
    private val mutableShakes = MutableStateFlow(emptyMap<String, Int>())
    override val shakes: StateFlow<Map<String, Int>> = mutableShakes.asStateFlow()

    @get:Synchronized
    @set:Synchronized
    override var isShut = false
        set(value) {
            if (field == value) return
            field = value
            slots.forEachIndexed { index, slot ->
                if (slot == null) return@forEachIndexed
                if (value) slot.waitsForRelease = true
                note(report(index, slot))
            }
        }

    @Synchronized
    override fun put(owner: String, state: PadState) {
        var index = slots.indexOfFirst { it?.owner == owner }
        if (index < 0) {
            index = slots.indexOf(null)
            if (index < 0) return
            slots[index] = Slot(owner).also { it.waitsForRelease = isShut }
        } else if (slots[index]?.state == state) {
            return
        }
        val slot = slots[index] ?: return
        slot.state = state
        if (!isShut && state.buttons.isEmpty()) slot.waitsForRelease = false
        note(report(index, slot))
    }

    @Synchronized
    override fun remove(owner: String) {
        val index = slots.indexOfFirst { it?.owner == owner }
        if (index >= 0) slots[index] = null
        mutableShakes.value -= owner
    }

    @Synchronized
    override fun shake(strengths: List<Int>) {
        mutableShakes.value = slots.zip(strengths)
            .mapNotNull { (slot, strength) -> if (slot == null || strength <= 0) null else slot.owner to strength }.toMap()
    }

    @Synchronized
    override fun rest() { mutableShakes.value = emptyMap() }

    @Synchronized
    override fun nextChange(): ByteArray? = changes.removeFirstOrNull()

    @Synchronized
    override fun all(): List<ByteArray> = slots.mapIndexedNotNull { index, slot -> slot?.let { report(index, it) } }

    private fun note(report: ByteArray) {
        // Nobody takes them while there is no game.
        if (changes.size == MOST_WAITING) changes.removeFirst()
        changes.addLast(report)
    }

    private fun report(index: Int, slot: Slot) =
        (if (slot.waitsForRelease) PadState(slot.state.model) else slot.state).report(index + 1)

    private companion object {
        const val SLOTS = 8
        const val MOST_WAITING = 32
    }
}
