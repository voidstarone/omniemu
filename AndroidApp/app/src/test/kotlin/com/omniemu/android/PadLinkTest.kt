package com.omniemu.android

import com.omniemu.android.mac.MacAnswer
import com.omniemu.android.mac.MacConnection
import com.omniemu.android.mac.PadLink
import com.omniemu.android.mac.PadLoan
import com.omniemu.android.protocol.GameOptions
import com.omniemu.android.protocol.PadNews
import com.omniemu.android.protocol.PadPlace
import com.omniemu.android.protocol.PadPress
import com.omniemu.android.stream.PadButton
import com.omniemu.android.stream.PadModel
import com.omniemu.android.stream.PadState
import com.omniemu.android.stream.Pads
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class PadLinkTest {
    /** Gives each answer once, then waits as the Mac does. */
    private class Mac(vararg answers: MacAnswer) : MacConnection {
        private val answers = answers.toMutableList()
        val asked = mutableListOf<String>()
        override suspend fun get(path: String): MacAnswer {
            asked += path
            return answers.removeFirstOrNull() ?: awaitCancellation()
        }
        override suspend fun post(path: String): MacAnswer {
            asked += path
            return MacAnswer.NONE
        }
    }

    private fun answer(text: String) = MacAnswer(200, text.toByteArray())

    @Test
    fun `settings of a game are read with their choices`() {
        val options = GameOptions.parse(
            "states\tusable\nsetting\tpicture\tPicture\tCRT\nchoice\tpicture\tpixels\tSharp Pixels\t0\n" +
                "choice\tpicture\tcrt\tCRT\t1\nsetting\tplayer1\tPlayer 1\tAutomatic\n",
        )
        assertEquals(listOf("Picture", "Player 1"), options.settings.map { it.title })
        assertEquals(listOf(false, true), options.settings[0].choices.map { it.isChosen })
        assertEquals(emptyList<Any>(), options.settings[1].choices)
    }

    @Test
    fun `news of the pads are read`() {
        assertEquals(
            PadNews(PadPlace.TV, listOf(PadPress.UP, PadPress.MENU)),
            PadNews.parse("pads\ttv\npress\tup\npress\tjump\npress\tmenu\n"),
        )
        assertNull(PadNews.parse("pads\tmoon\n"))
        assertNull(PadNews.parse(""))
    }

    @Test
    fun `presses arrive in order, and the Mac is told what is known`() = runTest {
        val mac = Mac(answer("pads\ttv\n"), answer("pads\ttv\npress\tleft\npress\tok\n"), answer("pads\tmac\n"))
        val link = PadLink { mac }
        val pressed = mutableListOf<PadPress>()
        backgroundScope.launch { link.run(pressed::add) }
        advanceTimeBy(100)
        assertEquals(listOf(PadPress.LEFT, PadPress.OK), pressed)
        assertEquals(listOf("/pads?place=&lends=0", "/pads?place=tv&lends=0", "/pads?place=tv&lends=0", "/pads?place=mac&lends=0"), mac.asked)
        assertEquals(PadPlace.MAC, link.place.value)
        link.move(PadPlace.TV)
        assertEquals("/pads/tv", mac.asked.last())
    }

    @Test
    fun `pads are lent only while the Mac wants them`() = runTest {
        val mac = Mac()
        val wanted = MutableStateFlow(false)
        val pads = Pads()
        backgroundScope.launch { PadLoan({ mac }, wanted, pads).run() }
        val start = PadState(PadModel.GAMECUBE, setOf(PadButton.A, PadButton.START), leftX = 1f, leftY = -1f, leftTrigger = 1f)
        pads.put("other", PadState())
        pads.put("cube", start)
        pads.remove("other")
        advanceTimeBy(300)
        assertEquals(emptyList<String>(), mac.asked)
        wanted.value = true
        advanceTimeBy(100)
        assertEquals("what TVPadsTests.swift reads", listOf("/pads/held?state=02030801ff7f018000000000ff00"), mac.asked)
        advanceTimeBy(500)
        assertEquals("it repeats itself", 2, mac.asked.size)
        wanted.value = false
        advanceTimeBy(2_000)
        assertEquals(2, mac.asked.size)
        assertEquals(PadNews(PadPlace.MAC, emptyList(), lends = true), PadNews.parse("pads\tmac\nlend\n"))
    }

    @Test
    fun `a Mac without an answer is asked again a little later`() = runTest {
        val mac = Mac(MacAnswer(404, ByteArray(0)), answer("pads\ttv\n"))
        val link = PadLink { mac }
        backgroundScope.launch { link.run {} }
        advanceTimeBy(500)
        assertNull(link.place.value)
        assertEquals(1, mac.asked.size)
        advanceTimeBy(1_000)
        assertEquals(PadPlace.TV, link.place.value)
    }
}
