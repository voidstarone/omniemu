package com.omniemu.android

import com.omniemu.android.box.BoxGeometry
import com.omniemu.android.box.BoxQuad
import com.omniemu.android.box.BoxShape
import com.omniemu.android.box.BoxSide
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same as BoxGeometryTests in OmniEmu. */
class BoxGeometryTest {
    private fun quads(yaw: Float, pitch: Float, corner: Float = 0f) =
        BoxGeometry(200f, 300f, BoxShape(2 / 3f, 0.1f, corner, 0.45f), yaw, pitch).quads

    private fun List<BoxQuad>.side(side: BoxSide) = single { it.side == side }

    @Test
    fun `an unturned box is its front, as large as asked`() {
        val front = quads(0f, 0f).single()
        assertEquals(BoxSide.FRONT, front.side)
        assertArrayEquals(floatArrayOf(-100f, -150f, 100f, -150f, 100f, 150f, -100f, 150f), front.corners, 0.01f)
        assertEquals(1f, front.brightness, 0.001f)
    }

    @Test
    fun `the spine meets the front`() {
        val quads = quads(BoxGeometry.RESTING_YAW, 0f)
        assertEquals(setOf(BoxSide.FRONT, BoxSide.SPINE), quads.map { it.side }.toSet())
        val front = quads.side(BoxSide.FRONT).corners
        val spine = quads.side(BoxSide.SPINE).corners
        assertArrayEquals(front.copyOfRange(0, 2), spine.copyOfRange(2, 4), 0.01f)
        assertArrayEquals(front.copyOfRange(6, 8), spine.copyOfRange(4, 6), 0.01f)
        assertTrue(spine[0] < spine[2])
    }

    @Test
    fun `it can be looked at from all around`() {
        val back = quads(180f, 0f).single()
        assertEquals(BoxSide.BACK, back.side)
        assertTrue("its text reads the right way", back.corners[0] < back.corners[2])
        assertTrue(quads(0f, 30f).any { it.side == BoxSide.BOTTOM })
        assertTrue(quads(0f, -30f).any { it.side == BoxSide.TOP })
        assertTrue(quads(-40f, 0f).any { it.side == BoxSide.RIGHT })
        assertTrue(quads(28f, 0f, corner = 0.03f).any { it.side == BoxSide.CORNER })
    }

    @Test
    fun `a shape is read`() {
        assertEquals(BoxShape(0.7f, 0.08f, 0f, 0.45f), BoxShape.parse("box\t0.7\t0.08\t0\t0.45\n"))
        assertNull(BoxShape.parse("box\t0\t0\t0\t0\n"))
        assertNull(BoxShape.parse("no box"))
    }
}
