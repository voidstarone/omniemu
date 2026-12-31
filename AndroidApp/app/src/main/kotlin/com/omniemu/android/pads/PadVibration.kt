package com.omniemu.android.pads

import android.hardware.input.InputManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import com.omniemu.android.stream.PadShakes
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest

/** The motors of the gamepads Android knows. */
class PadVibration(private val motors: PadShakes, private val devices: InputManager) {
    private val shaking = mutableSetOf<Int>()

    /** Until it is cancelled. */
    suspend fun run(): Unit = try {
        motors.shakes.collectLatest { shakes ->
            val strengths = shakes.mapNotNull { (owner, strength) -> AndroidPads.device(owner)?.let { it to strength } }.toMap()
            (shaking - strengths.keys).forEach { vibrator(it)?.cancel() }
            shaking.retainAll(strengths.keys)
            if (strengths.isEmpty()) awaitCancellation()
            while (true) {
                strengths.forEach { (id, strength) -> shake(id, strength) }
                delay(AGAIN_MS)
            }
        }
    } finally {
        shaking.forEach { vibrator(it)?.cancel() }
        shaking.clear()
    }

    private fun shake(id: Int, strength: Int) {
        // It ends by itself, should the app hang.
        vibrator(id)?.takeIf { it.hasVibrator() }?.vibrate(VibrationEffect.createOneShot(SHAKE_MS, strength)) ?: return
        shaking += id
    }

    @Suppress("DEPRECATION")
    private fun vibrator(id: Int): Vibrator? {
        val device = devices.getInputDevice(id) ?: return null
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) device.vibratorManager.defaultVibrator else device.vibrator
    }

    private companion object {
        const val SHAKE_MS = 1_000L
        const val AGAIN_MS = 500L
    }
}
