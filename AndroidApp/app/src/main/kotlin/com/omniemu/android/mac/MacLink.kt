package com.omniemu.android.mac

import com.omniemu.android.protocol.Library
import com.omniemu.android.protocol.MacStatus
import com.omniemu.android.protocol.PlayState
import com.omniemu.android.protocol.lines
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

sealed interface LinkState {
    data object Searching : LinkState
    data class Choosing(val macs: List<Mac>, val lastMac: String?) : LinkState
    data class Connecting(val mac: Mac) : LinkState

    /** The Mac's user is asked. */
    data class Asking(val mac: Mac, val code: String) : LinkState
    data class Refused(val mac: Mac) : LinkState

    /** @property revision changes with the library and its pictures */
    data class Ready(val mac: Mac, val library: Library, val revision: String) : LinkState
}

/** Finds a Mac, gets let in, and keeps the library and the state of the game up to date. */
class MacLink(
    private val finder: MacFinder,
    private val memory: MacMemory,
    private val connector: MacConnector,
    private val disk: CoroutineContext,
) {
    private sealed interface Wish {
        data class Use(val mac: Mac) : Wish
        data object Search : Wish

        /** The user picks among the Macs known already. */
        data object Choose : Wish

        /** The Mac is asked now instead of a little later. */
        data object Look : Wish
    }

    private val mutableState = MutableStateFlow<LinkState>(LinkState.Searching)
    private val mutablePlay = MutableStateFlow<PlayState>(PlayState.Idle)
    private val wishes = Channel<Wish>(Channel.UNLIMITED)
    private var current: Mac? = null

    @Volatile
    private var isAskingToPlay = false

    val state: StateFlow<LinkState> = mutableState.asStateFlow()
    val play: StateFlow<PlayState> = mutablePlay.asStateFlow()

    /** Null before there is a Mac. */
    @Volatile
    var connection: MacConnection? = null
        private set

    /** A game comes from the Mac: it is asked less, and may be too busy to answer. */
    @Volatile
    var isResting = false
        set(value) {
            if (field == value) return
            field = value
            wishes.trySend(Wish.Look)
        }

    /** Those that answered last, with the one in use. */
    @Volatile
    private var macs = emptyList<Mac>()

    /** There is another Mac to go to. */
    val canChoose: Boolean get() = state.value is LinkState.Ready && macs.size > 1

    fun choose(mac: Mac) { wishes.trySend(Wish.Use(mac)) }
    fun searchAgain() { wishes.trySend(Wish.Search) }
    fun showMacs() { wishes.trySend(Wish.Choose) }

    /** Until it is cancelled. Run again, it goes on with the same Mac. */
    suspend fun run(): Unit = coroutineScope {
        launch { lookAround() }
        var offered = emptyList<Mac>()
        while (true) {
            val mac = current ?: pick(offered).also { current = it }
            offered = follow(mac)
            current = null
            connection = null
        }
    }

    /** Another Mac may open OmniEmu later, or have been missed. A game has the network to itself. */
    private suspend fun lookAround() {
        while (true) {
            delay(LOOK_AROUND_MS)
            if (state.value !is LinkState.Ready || isResting) continue
            val found = finder.find()
            val used = (state.value as? LinkState.Ready)?.mac ?: continue
            // The one in use is there, even if its answer was lost.
            macs = if (found.any { it.id == used.id }) found else found + used
        }
    }

    suspend fun play(token: String, players: Int) {
        val connection = connection ?: return
        isAskingToPlay = true
        mutablePlay.value = PlayState.Starting
        try {
            val answer = connection.post("/play/$token?players=$players")
            val fields = if (answer.isOK) lines(answer.text).firstOrNull() else null
            mutablePlay.value = fields?.let(PlayState::parse) ?: PlayState.Failed("")
        } finally {
            isAskingToPlay = false
        }
        wishes.trySend(Wish.Look)
    }

    /** @param offered the Macs to pick from; they are looked for if there are none */
    private suspend fun pick(offered: List<Mac>): Mac {
        var found = offered
        while (true) {
            if (found.isEmpty()) {
                mutableState.value = LinkState.Searching
                found = finder.find()
                macs = found
            }
            when (found.size) {
                0 -> continue
                1 -> return found.single()
            }
            mutableState.value = LinkState.Choosing(found, withContext(disk) { memory.lastMac })
            found = answer()?.let { return it } ?: emptyList()
        }
    }

    /** The Mac the user picks, or null to search again. */
    private suspend fun answer(): Mac? {
        while (true) {
            when (val wish = wishes.receive()) {
                is Wish.Use -> return wish.mac
                Wish.Search -> return null
                Wish.Choose, Wish.Look -> continue
            }
        }
    }

    /** Returns when another Mac is wanted, or this one is gone: the Macs to pick from, or none to search. */
    private suspend fun follow(mac: Mac): List<Mac> {
        val key = withContext(disk) {
            memory.lastMac = mac.id
            memory.key(mac.id)
        }
        val connection = connector.connect(mac, key)
        this.connection = connection
        if ((mutableState.value as? LinkState.Ready)?.mac != mac) mutableState.value = LinkState.Connecting(mac)
        var silent = 0
        while (true) {
            silent = if (check(mac, key, connection)) 0 else silent + 1
            // A Mac that plays is busy, not gone.
            if (silent >= LOST_AFTER && !isResting) return emptyList()
            when (withTimeoutOrNull(pause()) { wishes.receive() }) {
                Wish.Search -> return emptyList()
                Wish.Choose -> return macs
                is Wish.Use, Wish.Look, null -> continue
            }
        }
    }

    private fun pause() = when {
        isResting -> RESTING_MS
        play.value is PlayState.Copying || play.value == PlayState.Starting -> SOON_MS
        else -> POLL_MS
    }

    /** False when the Mac does not answer. */
    private suspend fun check(mac: Mac, key: MacKey, connection: MacConnection): Boolean {
        val wasAskingToPlay = isAskingToPlay
        val answer = connection.get("/status")
        when (answer.status) {
            0 -> return false
            200 -> {
                val status = MacStatus.parse(answer.text)
                // One that is asked for meanwhile makes this old.
                if (!wasAskingToPlay && !isAskingToPlay) mutablePlay.value = status.play
                if ((state.value as? LinkState.Ready)?.revision != status.revision) load(mac, status.revision, connection)
            }
            401 -> {
                connection.post("/pair")
                mutableState.value = LinkState.Asking(mac, key.code)
            }
            403 -> mutableState.value = LinkState.Refused(mac)
        }
        return true
    }

    private suspend fun load(mac: Mac, revision: String, connection: MacConnection) {
        val answer = connection.get("/library")
        val library = (if (answer.isOK) Library.parse(answer.text) else null) ?: return
        mutableState.value = LinkState.Ready(mac, library, revision)
    }

    private companion object {
        const val POLL_MS = 1_500L
        const val SOON_MS = 400L
        const val RESTING_MS = 5_000L
        const val LOOK_AROUND_MS = 10_000L
        const val LOST_AFTER = 3
    }
}
