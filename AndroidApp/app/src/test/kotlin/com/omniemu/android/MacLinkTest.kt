package com.omniemu.android

import com.omniemu.android.mac.LinkState
import com.omniemu.android.mac.Mac
import com.omniemu.android.mac.MacAnswer
import com.omniemu.android.mac.MacConnection
import com.omniemu.android.mac.MacKey
import com.omniemu.android.mac.MacLink
import com.omniemu.android.mac.MacMemory
import com.omniemu.android.protocol.PlayState
import java.net.InetAddress
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

private class FakeMemory : MacMemory {
    override var lastMac: String? = null
    override fun key(macId: String) = MacKey("000007" + "0".repeat(26))
}

private class FakeConnection : MacConnection {
    val answers = mutableMapOf<String, MacAnswer>()
    val asked = mutableListOf<String>()

    fun answer(path: String, text: String, status: Int = 200) { answers[path] = MacAnswer(status, text.toByteArray()) }
    override suspend fun get(path: String) = ask(path)
    override suspend fun post(path: String) = ask(path)
    private fun ask(path: String): MacAnswer {
        asked += path
        return answers[path] ?: MacAnswer(404, ByteArray(0))
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class MacLinkTest {
    private val studio = Mac("A", "Studio", InetAddress.getByAddress(byteArrayOf(10, 0, 0, 2)))
    private val cabinet = Mac("B", "Cabinet", InetAddress.getByAddress(byteArrayOf(10, 0, 0, 3)))
    private val connection = FakeConnection()
    private val memory = FakeMemory()
    private var macs = listOf(studio)

    private fun TestScope.link(): MacLink {
        val finder = com.omniemu.android.mac.MacFinder { delay(1000); macs }
        return MacLink(finder, memory, { _, _ -> connection }, StandardTestDispatcher(testScheduler))
    }

    private fun letIn() {
        connection.answer("/status", "revision\tr1\nplay\tidle\n")
        connection.answer("/library", "omniemu\t1\nshelf\tcovers\tDOS\ngame\tcc\t\tDOOM\t1993\n")
    }

    @Test
    fun `it waits to be let in, then shows the library`() = runTest {
        connection.answer("/status", "", 401)
        val link = link()
        backgroundScope.launch { link.run() }
        advanceTimeBy(1_100)
        assertEquals(LinkState.Asking(studio, "0007"), link.state.value)
        assertTrue("/pair" in connection.asked)
        letIn()
        advanceTimeBy(2_000)
        assertEquals("DOOM", (link.state.value as LinkState.Ready).library.shelves[0].games[0].title)
        assertEquals("A", memory.lastMac)
        advanceTimeBy(10_000)
        assertEquals("only once while it stays the same", 1, connection.asked.count { it == "/library" })
    }

    @Test
    fun `one of several Macs is chosen`() = runTest {
        macs = listOf(studio, cabinet)
        memory.lastMac = "B"
        letIn()
        val link = link()
        backgroundScope.launch { link.run() }
        advanceTimeBy(1_100)
        assertEquals(LinkState.Choosing(macs, "B"), link.state.value)
        link.choose(cabinet)
        advanceTimeBy(100)
        assertEquals(cabinet, (link.state.value as LinkState.Ready).mac)
        link.searchAgain()
        advanceTimeBy(100)
        assertEquals(LinkState.Searching, link.state.value)
    }

    @Test
    fun `a Mac that comes later can be chosen`() = runTest {
        letIn()
        val link = link()
        backgroundScope.launch { link.run() }
        advanceTimeBy(1_100)
        assertFalse("there is only one", link.canChoose)
        macs = listOf(cabinet) // the one in use is missed this time
        advanceTimeBy(12_000)
        assertTrue(link.canChoose)
        link.showMacs()
        advanceTimeBy(100)
        assertEquals("at once, without a search", LinkState.Choosing(listOf(cabinet, studio), "A"), link.state.value)
        assertFalse("Back leaves from here", link.canChoose)
        link.choose(cabinet)
        advanceTimeBy(100)
        assertEquals(cabinet, (link.state.value as LinkState.Ready).mac)
    }

    @Test
    fun `other Macs are not looked for while a game plays`() = runTest {
        letIn()
        val link = link()
        backgroundScope.launch { link.run() }
        advanceTimeBy(1_100)
        link.isResting = true
        macs = listOf(studio, cabinet)
        advanceTimeBy(30_000)
        assertFalse(link.canChoose)
        link.isResting = false
        advanceTimeBy(12_000)
        assertTrue(link.canChoose)
    }

    @Test
    fun `a Mac that is gone is looked for, but not while it plays`() = runTest {
        letIn()
        val link = link()
        backgroundScope.launch { link.run() }
        advanceTimeBy(1_100)
        connection.answers["/status"] = MacAnswer.NONE
        link.isResting = true
        advanceTimeBy(60_000)
        assertTrue(link.state.value is LinkState.Ready)
        link.isResting = false
        macs = emptyList()
        advanceTimeBy(5_000)
        assertEquals(LinkState.Searching, link.state.value)
    }

    @Test
    fun `a game is started`() = runTest {
        letIn()
        val link = link()
        backgroundScope.launch { link.run() }
        advanceTimeBy(1_100)
        connection.answer("/play/cc?players=2", "play\tcopying\t5\n")
        connection.answer("/status", "revision\tr1\nplay\tcopying\t60\n")
        link.play("cc", 2)
        advanceTimeBy(100)
        assertEquals(PlayState.Copying(60), link.play.value)
        connection.answers.remove("/play/cc?players=2")
        link.play("cc", 2)
        assertEquals(PlayState.Failed(""), link.play.value)
    }
}
