package com.omniemu.android

import com.omniemu.android.mac.Mac
import com.omniemu.android.mac.MacKey
import com.omniemu.android.protocol.GameOptions
import com.omniemu.android.protocol.GamePage
import com.omniemu.android.protocol.Library
import com.omniemu.android.protocol.MacStatus
import com.omniemu.android.protocol.PlayState
import com.omniemu.android.protocol.SavedState
import java.net.InetAddress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ProtocolTest {
    private val text = "omniemu\t1\nshelf\trecent\tContinue Playing\ngame\taa\tg\tTime Crisis 2\t2001\n" +
        "shelf\tcovers\tPlayStation 2\ngame\tbb\t\tOkami\t2006\ngame\taa\tg\tTime Crisis 2\t2001\n" +
        "nonsense\nshelf\tcovers\tDOS\ngame\tcc\tf\tDOOM\t\n"

    @Test
    fun `a library is read shelf by shelf`() {
        val library = Library.parse(text)!!
        assertEquals(listOf(1, 2, 1), library.shelves.map { it.games.size })
        assertTrue(library.shelves[0].isRecent)
        assertTrue(library.shelves[2].games[0].isFavorite)
        assertEquals("", library.shelves[2].games[0].year)
        assertTrue(library.hasLightGunGames)
        assertEquals(listOf("Continue Playing", "PlayStation 2"), library.onlyLightGunGames().shelves.map { it.title })
        assertNull(Library.parse("something else\n"))
        assertNull(Library.parse(""))
    }

    @Test
    fun `a page has buttons, columns of facts and a summary`() {
        val page = GamePage.parse("button\tPlay\nbutton\t2 Players\nfact\t0\t1999\nfact\t1\tPS2\nfact\t0\tSega\nsummary\tLong ago\n")
        assertEquals(listOf("Play", "2 Players"), page.buttons)
        assertEquals(listOf(listOf("1999", "Sega"), listOf("PS2")), page.facts)
        assertEquals("Long ago", page.summary)
    }

    @Test
    fun `the state of the game is read`() {
        assertEquals(MacStatus("r1", PlayState.Copying(40)), MacStatus.parse("revision\tr1\nplay\tcopying\t40\n"))
        assertEquals(PlayState.Failed("No core"), MacStatus.parse("play\tfailed\tNo core\n").play)
        assertEquals(PlayState.Idle, MacStatus.parse("play\tsomething\n").play)
        val options = GameOptions.parse("said\tState Saved\nstates\tusable\nstate\ts1\tToday\n")
        assertTrue(options.canUseStates)
        assertEquals(listOf(SavedState("s1", "Today")), options.states)
        assertEquals("State Saved", options.said)
        assertFalse(GameOptions.parse("").canUseStates)
    }

    @Test
    fun `a Mac tells its name`() {
        val from = InetAddress.getByAddress(byteArrayOf(10, 0, 0, 2))
        assertEquals(Mac("AB", "Studio", from), Mac.parse("OmniEmu!\t1\tAB\tStudio\n", from))
        assertNull(Mac.parse("OmniEmu!\t2\tAB\tStudio\n", from))
        assertNull(Mac.parse("OmniEmu?", from))
    }

    @Test
    fun `the code is the one the Mac shows`() {
        assertEquals("7215", MacKey("ffffff" + "0".repeat(26)).code)
        assertEquals("0001", MacKey("000001" + "0".repeat(26)).code)
        val key = MacKey.random()
        assertTrue(key.text.matches(Regex("[0-9a-f]{32}")))
    }
}
