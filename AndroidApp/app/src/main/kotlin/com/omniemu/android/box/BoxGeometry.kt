package com.omniemu.android.box

import com.omniemu.android.protocol.lines
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin
import kotlin.math.tan

enum class BoxSide {
    FRONT, BACK, SPINE, RIGHT, TOP, BOTTOM,

    /** What goes round the corners, where they are round. */
    CORNER;

    val path: String get() = name.lowercase()
}

/**
 * Lengths are per height of the box.
 * @property shade how black a side is that is seen edge on
 */
data class BoxShape(val width: Float, val depth: Float, val cornerRadius: Float, val shade: Float) {
    companion object {
        fun parse(text: String): BoxShape? {
            val fields = lines(text).firstOrNull { it.size == 5 && it[0] == "box" } ?: return null
            val numbers = fields.drop(1).mapNotNull(String::toFloatOrNull)
            if (numbers.size != 4 || numbers[0] <= 0) return null
            return BoxShape(numbers[0], numbers[1], numbers[2], numbers[3])
        }
    }
}

/**
 * A side as it is seen.
 * @property corners x and y of the picture's top left, top right, bottom right and bottom left, from the middle of the box
 * @property brightness 1 when it looks at the viewer, 0 edge on
 */
class BoxQuad(val side: BoxSide, val width: Float, val height: Float, val corners: FloatArray, val brightness: Float)

/**
 * A game's box turned in space and seen in perspective. Unturned, its front has the size [width] by [height].
 * The same as BoxGeometry.swift in OmniEmu; change both together.
 * @param yaw in degrees; positive brings the spine into view
 * @param pitch in degrees; positive brings the bottom into view
 */
class BoxGeometry(private val width: Float, private val height: Float, shape: BoxShape, yaw: Float, pitch: Float) {
    /** x to the right, y down, z to the viewer. */
    private data class Vector(val x: Float, val y: Float, val z: Float) {
        operator fun plus(o: Vector) = Vector(x + o.x, y + o.y, z + o.z)
        fun aboutX(a: Float) = Vector(x, y * cos(a) - z * sin(a), y * sin(a) + z * cos(a))
        fun aboutY(a: Float) = Vector(x * cos(a) + z * sin(a), y, -x * sin(a) + z * cos(a))
        fun aboutZ(a: Float) = Vector(x * cos(a) - y * sin(a), x * sin(a) + y * cos(a), z)
    }

    /** [away] from the middle, turned about each axis, then moved along the front. */
    private class Place(
        val side: BoxSide, val width: Float, val height: Float, val away: Float,
        val x: Float = 0f, val y: Float = 0f, val z: Float = 0f, val moved: Vector = Vector(0f, 0f, 0f),
    )

    private val depth = height * shape.depth
    private val radius = height * shape.cornerRadius
    private val eye = max(max(width, height), 1f) * EYE_DISTANCE
    private val yaw = yaw * DEGREE
    private val pitch = pitch * DEGREE

    /** The sides in view, none of which cover each other but the first ones, the bends. */
    val quads: List<BoxQuad> get() = (strips() + sides()).filter(::isVisible).map(::quad)

    private fun sides() = listOf(
        Place(BoxSide.FRONT, width, height, depth / 2),
        Place(BoxSide.BACK, width, height, depth / 2, y = 2 * QUARTER),
        Place(BoxSide.SPINE, depth, height, width / 2, y = -QUARTER),
        Place(BoxSide.RIGHT, depth, height, width / 2, y = QUARTER),
        Place(BoxSide.TOP, width, depth, height / 2, x = QUARTER),
        Place(BoxSide.BOTTOM, width, depth, height / 2, x = -QUARTER),
    )

    private fun strips(): List<Place> {
        if (radius <= 0) return emptyList()
        val step = QUARTER / STRIPS_PER_CORNER
        // A little longer than the bend, so that no gaps show between them.
        val length = 2 * radius * tan(step / 2) + STRIP_OVERLAP * height
        return List(4 * STRIPS_PER_CORNER) { index ->
            val angle = (index + 0.5f) * step
            val moved = Vector(
                (width / 2 - radius) * if (cos(angle) > 0) 1 else -1, (height / 2 - radius) * if (sin(angle) > 0) 1 else -1, 0f,
            )
            Place(BoxSide.CORNER, depth, length, radius * cos(step / 2), y = QUARTER, z = angle, moved = moved)
        }
    }

    private fun Vector.turned() = aboutY(yaw).aboutX(pitch)
    private fun Place.turned(v: Vector) = v.aboutX(x).aboutY(y).aboutZ(z).turned()

    /** The front of a box that is not turned is at the screen. */
    private fun Place.seen(x: Float, y: Float) = turned(Vector(x, y, away)) + moved.turned() + Vector(0f, 0f, -depth / 2)

    private fun isVisible(place: Place): Boolean {
        val middle = place.seen(0f, 0f)
        val looks = place.turned(Vector(0f, 0f, 1f))
        return looks.z * (eye - middle.z) - looks.x * middle.x - looks.y * middle.y > 0.001f
    }

    private fun quad(place: Place): BoxQuad {
        val corners = CLOCKWISE.flatMap { (x, y) ->
            val at = place.seen(x * place.width, y * place.height)
            val nearness = 1 - at.z / eye
            listOf(at.x / nearness, at.y / nearness)
        }
        return BoxQuad(
            place.side, place.width, place.height, corners.toFloatArray(), max(place.turned(Vector(0f, 0f, 1f)).z, 0f),
        )
    }

    companion object {
        /** Degrees a box is turned by to show its spine. */
        const val RESTING_YAW = 28f
        const val MOST_PITCH = 55f
        private const val EYE_DISTANCE = 2.6f
        private const val STRIPS_PER_CORNER = 6
        private const val STRIP_OVERLAP = 0.001f
        private const val DEGREE = (PI / 180).toFloat()
        private const val QUARTER = (PI / 2).toFloat()
        private val CLOCKWISE = listOf(-0.5f to -0.5f, 0.5f to -0.5f, 0.5f to 0.5f, -0.5f to 0.5f)
    }
}
