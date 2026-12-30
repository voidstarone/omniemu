package com.omniemu.android.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.ui.geometry.Offset
import com.omniemu.android.box.BoxGeometry
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** As SwiftUI's spring of 0.6 seconds with a bounce of 0.12, which the Mac uses. */
val BoxSpring = spring<Float>(dampingRatio = 0.88f, stiffness = 110f)

/** How a box is turned, by hand or by itself. In degrees. */
class BoxTurn(private val scope: CoroutineScope) {
    private val yawAnimation = Animatable(0f)
    private val pitchAnimation = Animatable(0f)

    val yaw get() = yawAnimation.value
    val pitch get() = pitchAnimation.value

    /** Upright again, the short way round. */
    fun to(yaw: Float) = go(yaw + ((this.yaw - yaw) / 360).roundToInt() * 360, 0f)

    fun by(yaw: Float, pitch: Float) = go(yawAnimation.targetValue + yaw, pitchAnimation.targetValue + pitch)

    /** @param way of the finger, in dp */
    fun drag(way: Offset) {
        scope.launch {
            yawAnimation.snapTo(yaw + way.x * DEGREES_PER_DP)
            pitchAnimation.snapTo(upright(pitch - way.y * DEGREES_PER_DP))
        }
    }

    /** @param speed in dp per second */
    fun letGo(speed: Offset) {
        val turning = speed * DEGREES_PER_DP
        go(yaw + turning.x * GOES_ON, pitch - turning.y * GOES_ON, turning.x, -turning.y)
    }

    private fun go(yaw: Float, pitch: Float, yawSpeed: Float = yawAnimation.velocity, pitchSpeed: Float = pitchAnimation.velocity) {
        scope.launch { yawAnimation.animateTo(yaw, BoxSpring, yawSpeed) }
        scope.launch { pitchAnimation.animateTo(upright(pitch), BoxSpring, pitchSpeed) }
    }

    private fun upright(pitch: Float) = pitch.coerceIn(-BoxGeometry.MOST_PITCH, BoxGeometry.MOST_PITCH)

    private companion object {
        const val DEGREES_PER_DP = 0.45f

        /** Seconds it keeps turning for once it is let go. */
        const val GOES_ON = 0.15f
    }
}
