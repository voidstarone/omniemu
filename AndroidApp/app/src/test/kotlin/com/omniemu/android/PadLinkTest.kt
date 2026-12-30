package com.omniemu.android

import com.omniemu.android.mac.MacAnswer
import com.omniemu.android.mac.MacConnection
import com.omniemu.android.mac.PadLink
import com.omniemu.android.protocol.GameOptions
import com.omniemu.android.protocol.PadNews
import com.omniemu.android.protocol.PadPlace
import com.omniemu.android.protocol.PadPress
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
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
        assertEquals(listOf("/pads", "/pads?place=tv", "/pads?place=tv", "/pads?place=mac"), mac.asked)
        assertEquals(PadPlace.MAC, link.place.value)
        link.move(PadPlace.TV)
        assertEquals("/pads/tv", mac.asked.last())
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
