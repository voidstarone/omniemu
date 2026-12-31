package com.omniemu.android

import com.omniemu.android.stream.FrameAssembler
import com.omniemu.android.stream.GunButton
import com.omniemu.android.stream.Nv21
import com.omniemu.android.stream.Packet
import com.omniemu.android.stream.SoundBuffer
import com.omniemu.android.stream.TouchGun
import com.omniemu.android.stream.VideoCodec
import com.omniemu.android.stream.VideoFormat
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StreamTest {
    private val shown = mutableListOf<Int>()
    private val frames = FrameAssembler { data, size, number ->
        assertEquals(Packet.PAYLOAD * 2 + 100, size)
        for (i in 0 until size) assertEquals((number * 7 + i / Packet.PAYLOAD).toByte(), data[i])
        shown += number
    }

    private fun add(number: Int, part: Int, isKey: Boolean = false) {
        val payload = ByteArray(if (part == 2) 100 else Packet.PAYLOAD) { (number * 7 + part).toByte() }
        val bytes = Packet(5, Packet.VIDEO, isKey, number, part, 3, payload).bytes()
        frames.add(Packet.read(bytes, bytes.size)!!)
    }

    private fun whole(number: Int, isKey: Boolean = false) = repeat(3) { add(number, it, isKey) }

    @Test
    fun `packets are read as they were written`() {
        val bytes = Packet(-2, Packet.VIDEO, true, 70_000, 40_000, 50_000, byteArrayOf(1, 2, 3)).bytes()
        val packet = Packet.read(bytes, bytes.size)!!
        assertEquals(listOf(-2, Packet.VIDEO, 70_000, 40_000, 50_000, 3), with(packet) { listOf(session, type, number, part, parts, size) })
        assertTrue(packet.isKeyFrame)
        assertEquals("OEM1", String(bytes, 0, 4))
        assertNull(Packet.read(ByteArray(40), 40))
        assertNull(Packet.read(bytes, 10))
    }

    @Test
    fun `a camera picture is split and numbered`() {
        val image = ByteArray(2500) { it.toByte() }
        val packets = Packet.camera(image, 9, 4).map { it.bytes() }.map { Packet.read(it, it.size)!! }
        assertEquals(listOf(1200, 1200, 100), packets.map { it.size })
        assertEquals(listOf(0, 1, 2), packets.map { it.part })
        assertTrue(packets.all { it.type == Packet.CAMERA && it.number == 9 && it.session == 4 && it.parts == 3 })
        assertEquals(image.toList(), packets.flatMap { it.data.drop(it.offset).take(it.size) })
    }

    @Test
    fun `a camera picture is turned upright`() {
        val picture = Nv21(4, 2, byteArrayOf(1, 2, 3, 4, 5, 6, 7, 8, 10, 11, 20, 21))
        fun turned(degrees: Int) = picture.turned(degrees).let { Triple(it.width, it.height, it.bytes.toList().map(Byte::toInt)) }
        assertEquals(Triple(2, 4, listOf(5, 1, 6, 2, 7, 3, 8, 4, 10, 11, 20, 21)), turned(90))
        assertEquals(Triple(4, 2, listOf(8, 7, 6, 5, 4, 3, 2, 1, 20, 21, 10, 11)), turned(180))
        assertEquals(Triple(2, 4, listOf(4, 8, 3, 7, 2, 6, 1, 5, 20, 21, 10, 11)), turned(-90))
        assertEquals(4, turned(360).first)
    }

    @Test
    fun `a hello tells the format`() {
        fun hello(width: Int, codec: Int) = Packet(
            1, Packet.HELLO,
            data = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).putInt(width).putInt(1080).putInt(codec).array(),
        )
        assertEquals(VideoFormat(1920, 1080, VideoCodec.H264), VideoFormat.read(hello(1920, 1)))
        assertNull(VideoFormat.read(hello(1920, 9)))
        assertNull(VideoFormat.read(hello(100_000, 1)))
    }

    @Test
    fun `frames start with a key frame and stay in order`() {
        whole(1)
        assertEquals(emptyList<Int>(), shown)
        whole(2, isKey = true)
        // One overtakes another, in parts that are mixed up.
        add(3, 2); add(4, 1); add(3, 0); add(4, 0); add(4, 2)
        assertEquals(listOf(2), shown)
        add(3, 1)
        add(3, 1)
        assertEquals(listOf(2, 3, 4), shown)
    }

    @Test
    fun `a lost frame needs a key frame`() {
        whole(1, isKey = true)
        whole(3)
        whole(4)
        assertTrue(frames.needsKeyFrame)
        whole(5)
        whole(6, isKey = true)
        whole(7)
        assertEquals(listOf(1, 6, 7), shown)
        assertEquals(4, frames.lost)
    }

    @Test
    fun `sound waits until there is some, and does not pile up`() {
        val sound = SoundBuffer()
        val out = ShortArray(480)
        fun write(frames: Int) = sound.write(
            Packet(1, Packet.SOUND, data = ByteBuffer.allocate(frames * 4).order(ByteOrder.LITTLE_ENDIAN).apply { repeat(frames * 2) { putShort(9) } }.array()),
        )
        write(240)
        sound.read(out)
        assertTrue(out.all { it == 0.toShort() })
        repeat(5) { write(240) }
        sound.read(out)
        assertTrue(out.all { it == 9.toShort() })
        repeat(20) { write(240) }
        sound.read(out)
        assertEquals(SoundBuffer.START - 240, sound.waiting)
    }

    @Test
    fun `a short touch is not missed`() {
        val gun = TouchGun()
        gun.aim(0.5f, 1.2f)
        gun.press(GunButton.TRIGGER, true)
        gun.press(GunButton.TRIGGER, false)
        val down = gun.nextPress()!!
        assertEquals(listOf<Byte>(1, 0xFF.toByte(), 7, 0xFF.toByte(), 15, 0, 0, 0, 0, 1, 0), down.toList())
        assertEquals(0, gun.nextPress()!![9].toInt())
        assertNull(gun.nextPress())
        gun.press(GunButton.FRONT_BARREL, true)
        gun.isShut = true
        assertEquals(0, gun.report()[9].toInt())
        assertNotNull(gun.nextPress())
    }
}
