package com.omniemu.android.pads

import android.hardware.input.InputManager
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import com.omniemu.android.stream.PadBoard
import com.omniemu.android.stream.PadButton
import com.omniemu.android.stream.PadModel
import com.omniemu.android.stream.PadState

/**
 * The gamepads Android knows, over USB or Bluetooth: it does not matter which. Hears of the events of the window in
 * front, on the main thread.
 */
class AndroidPads(private val board: PadBoard, private val devices: InputManager) : InputManager.InputDeviceListener {
    private class Pad(val model: PadModel, val hasLetters: Boolean) {
        val keys = mutableSetOf<PadButton>()
        var axes = PadState()

        /** From the d-pad and the triggers, which some pads send as axes. */
        var pushed = emptySet<PadButton>()
    }

    private val pads = mutableMapOf<Int, Pad>()

    fun start() = devices.registerInputDeviceListener(this, null)

    fun stop() {
        devices.unregisterInputDeviceListener(this)
        pads.keys.toList().forEach(::onInputDeviceRemoved)
    }

    override fun onInputDeviceAdded(deviceId: Int) = Unit
    override fun onInputDeviceChanged(deviceId: Int) = Unit
    override fun onInputDeviceRemoved(deviceId: Int) {
        if (pads.remove(deviceId) != null) board.remove(owner(deviceId))
    }

    /** True for a key that is a gamepad's. */
    fun take(event: KeyEvent): Boolean {
        val pad = padOf(event.device ?: return false) ?: return false
        val button = (if (pad.hasLetters) LETTERS else PLACES)[event.keyCode] ?: KEYS[event.keyCode] ?: return false
        if (event.action == KeyEvent.ACTION_DOWN) pad.keys += button else pad.keys -= button
        put(event.deviceId, pad)
        return true
    }

    /** True for a gamepad's sticks. */
    fun take(event: MotionEvent): Boolean {
        if (!event.isFromSource(InputDevice.SOURCE_JOYSTICK) || event.action != MotionEvent.ACTION_MOVE) return false
        val pad = padOf(event.device ?: return false) ?: return false
        fun axis(axis: Int) = event.getAxisValue(axis)
        val left = maxOf(axis(MotionEvent.AXIS_LTRIGGER), axis(MotionEvent.AXIS_BRAKE))
        val right = maxOf(axis(MotionEvent.AXIS_RTRIGGER), axis(MotionEvent.AXIS_GAS))
        // Android counts down as positive.
        pad.axes = PadState(
            pad.model, emptySet(), axis(MotionEvent.AXIS_X), -axis(MotionEvent.AXIS_Y),
            axis(MotionEvent.AXIS_Z), -axis(MotionEvent.AXIS_RZ), left, right,
        )
        val hatX = axis(MotionEvent.AXIS_HAT_X)
        val hatY = axis(MotionEvent.AXIS_HAT_Y)
        pad.pushed = buildSet {
            if (hatX < -HALF) add(PadButton.LEFT)
            if (hatX > HALF) add(PadButton.RIGHT)
            if (hatY < -HALF) add(PadButton.UP)
            if (hatY > HALF) add(PadButton.DOWN)
            if (left > HALF) add(PadButton.L2)
            if (right > HALF) add(PadButton.R2)
        }
        put(event.deviceId, pad)
        return true
    }

    private fun put(id: Int, pad: Pad) = board.put(owner(id), pad.axes.copy(model = pad.model, buttons = pad.keys + pad.pushed))

    private fun padOf(device: InputDevice): Pad? {
        // The light guns call themselves joysticks too, and remotes have a d-pad.
        if (!device.supportsSource(InputDevice.SOURCE_GAMEPAD) || device.isVirtual || device.vendorId == GUN_VENDOR) return null
        return pads.getOrPut(device.id) { Pad(modelOf(device), hasLetters = device.vendorId == NINTENDO) }
    }

    private fun modelOf(device: InputDevice) = when (device.vendorId to device.productId) {
        SONY to 0x05C4, SONY to 0x09CC, SONY to 0x0BA0 -> PadModel.DUALSHOCK4
        SONY to 0x0CE6, SONY to 0x0DF2 -> PadModel.DUALSENSE
        else -> PadModel.STANDARD
    }

    companion object {
        private const val OWNER = "android "
        private fun owner(id: Int) = "$OWNER$id"

        /** The number of the input device; null for a pad that is none. */
        fun device(owner: String): Int? = if (owner.startsWith(OWNER)) owner.removePrefix(OWNER).toIntOrNull() else null

        private const val HALF = 0.5f
        private const val SONY = 0x054C
        private const val NINTENDO = 0x057E
        private const val GUN_VENDOR = 0x0483

        /** Android names the four after an Xbox pad's places, but after the letters on Nintendo's. */
        private val PLACES = mapOf(
            KeyEvent.KEYCODE_BUTTON_A to PadButton.B, KeyEvent.KEYCODE_BUTTON_B to PadButton.A,
            KeyEvent.KEYCODE_BUTTON_X to PadButton.Y, KeyEvent.KEYCODE_BUTTON_Y to PadButton.X,
        )
        private val LETTERS = mapOf(
            KeyEvent.KEYCODE_BUTTON_A to PadButton.A, KeyEvent.KEYCODE_BUTTON_B to PadButton.B,
            KeyEvent.KEYCODE_BUTTON_X to PadButton.X, KeyEvent.KEYCODE_BUTTON_Y to PadButton.Y,
        )
        private val KEYS = mapOf(
            KeyEvent.KEYCODE_BUTTON_SELECT to PadButton.SELECT, KeyEvent.KEYCODE_BUTTON_START to PadButton.START,
            KeyEvent.KEYCODE_BUTTON_L1 to PadButton.L, KeyEvent.KEYCODE_BUTTON_R1 to PadButton.R,
            KeyEvent.KEYCODE_BUTTON_L2 to PadButton.L2, KeyEvent.KEYCODE_BUTTON_R2 to PadButton.R2,
            KeyEvent.KEYCODE_BUTTON_THUMBL to PadButton.L3, KeyEvent.KEYCODE_BUTTON_THUMBR to PadButton.R3,
            KeyEvent.KEYCODE_DPAD_UP to PadButton.UP, KeyEvent.KEYCODE_DPAD_DOWN to PadButton.DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT to PadButton.LEFT, KeyEvent.KEYCODE_DPAD_RIGHT to PadButton.RIGHT,
        )
    }
}
