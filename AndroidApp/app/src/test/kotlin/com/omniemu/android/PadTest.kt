package com.omniemu.android

import com.omniemu.android.stream.GameCubeReport
import com.omniemu.android.stream.PadButton
import com.omniemu.android.stream.PadModel
import com.omniemu.android.stream.PadState
import com.omniemu.android.stream.Pads
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PadTest {
    private fun hex(bytes: ByteArray?) = bytes?.joinToString("") { "%02x".format(it) }

    /** InputRouteTests.swift in OmniEmu reads the same. */
    @Test
    fun `a report has the layout the Mac reads`() {
        val state = PadState(PadModel.GAMECUBE, setOf(PadButton.A, PadButton.START), leftX = 1f, leftY = -1f, leftTrigger = 1f)
        assertEquals("02030801ff7f018000000000ff00", hex(state.report(2)))
    }

    @Test
    fun `pads keep their slots`() {
        val pads = Pads()
        pads.put("a", PadState())
        pads.put("b", PadState())
        pads.remove("a")
        assertEquals(listOf(2), pads.all().map { it[0].toInt() })
        pads.put("c", PadState())
        assertEquals(listOf(1, 2), pads.all().map { it[0].toInt() })
    }

    @Test
    fun `every press is told, and none that belongs to the menu`() {
        val pads = Pads()
        fun buttons() = generateSequence { pads.nextChange() }.map { it[2].toInt() }.toList()
        val held = PadState(buttons = setOf(PadButton.B))
        pads.put("a", held)
        pads.put("a", PadState())
        assertEquals(listOf(1, 0), buttons())
        pads.isShut = true
        pads.put("a", held)
        pads.isShut = false
        assertEquals("the press that closed the menu", setOf(0), buttons().toSet())
        pads.put("a", PadState())
        pads.put("a", held)
        assertEquals(listOf(0, 1), buttons())
    }

    @Test
    fun `motors are told by pad`() {
        val pads = Pads()
        pads.put("a", PadState())
        pads.put("b", PadState())
        pads.shake(listOf(0, 200, 90, 0, 0, 0, 0, 0))
        assertEquals(mapOf("b" to 200), pads.shakes.value)
        pads.remove("b")
        assertEquals(emptyMap<String, Int>(), pads.shakes.value)
        pads.shake(listOf(31))
        pads.rest()
        assertEquals(emptyMap<String, Int>(), pads.shakes.value)
        assertEquals("1100010001", hex(GameCubeReport.shake(listOf(31, 32, 0, 255))))
    }

    @Test
    fun `the GameCube adapter has four sockets`() {
        val reader = GameCubeReport()
        val report = ByteArray(GameCubeReport.SIZE).also { it[0] = 0x21 }
        fun put(vararg bytes: Int) = bytes.forEachIndexed { i, byte -> report[10 + i] = byte.toByte() }
        assertEquals(listOf(null, null, null, null), reader.read(report, report.size))
        put(0x10, 0, 0, 130, 120, 128, 128, 30, 40)
        assertEquals(PadState(PadModel.GAMECUBE), reader.read(report, report.size)!![1])
        put(0x10, 0b1000_0001, 0b0000_1011, 230, 120, 28, 128, 210, 40)
        assertEquals(
            PadState(PadModel.GAMECUBE, setOf(PadButton.A, PadButton.UP, PadButton.START, PadButton.R, PadButton.L2), leftX = 1f, rightX = -1f, leftTrigger = 1f),
            reader.read(report, report.size)!![1],
        )
        assertNull(reader.read(report, 5))
        assertNull(reader.read(ByteArray(GameCubeReport.SIZE), GameCubeReport.SIZE))
    }
}
