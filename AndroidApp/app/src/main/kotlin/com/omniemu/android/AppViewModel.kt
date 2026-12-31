package com.omniemu.android

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.omniemu.android.mac.LinkState
import com.omniemu.android.mac.Mac
import com.omniemu.android.mac.MacLink
import com.omniemu.android.mac.PadLink
import com.omniemu.android.mac.PadLoan
import com.omniemu.android.mac.Pictures
import com.omniemu.android.protocol.Game
import com.omniemu.android.protocol.GameOptions
import com.omniemu.android.protocol.GamePage
import com.omniemu.android.protocol.PadPlace
import com.omniemu.android.protocol.PadPress
import com.omniemu.android.protocol.PlayState
import com.omniemu.android.protocol.SavedState
import com.omniemu.android.stream.GameCamera
import com.omniemu.android.stream.GameStream
import com.omniemu.android.stream.PadReports
import com.omniemu.android.stream.StreamState
import com.omniemu.android.stream.TouchGun
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** Why there is no game. */
sealed interface Failure {
    /** In the Mac's words. */
    data class Told(val reason: String) : Failure
    data object EndedRightAway : Failure
    data object NothingArrives : Failure
    data object NoAnswer : Failure
    data object NoPicture : Failure
}

/** The menu over a running game. */
sealed interface MenuState {
    /** @property options null until the Mac told them */
    data class Main(val options: GameOptions?) : MenuState
    data class States(val options: GameOptions) : MenuState
    data class AsksToLoad(val state: SavedState, val options: GameOptions) : MenuState
    data object Waits : MenuState

    /** @property id of the setting whose choices are shown */
    data class Setting(val id: String, val options: GameOptions) : MenuState

    /** @property text null when it went wrong */
    data class Says(val text: String?, val options: GameOptions?) : MenuState
}

data class AppState(
    val onlyLightGunGames: Boolean = false,
    /** Whose page is open. */
    val game: Game? = null,
    val page: GamePage? = null,
    val isStarting: Boolean = false,
    val failure: Failure? = null,
    val bill: String? = null,
    val menu: MenuState? = null,
) {
    /** Nothing is open over the shelves. */
    val isAtHome: Boolean get() = game == null && !isStarting && failure == null && bill == null
}

class AppViewModel(
    private val link: MacLink,
    val pictures: Pictures,
    val stream: GameStream,
    val camera: GameCamera,
    private val stopping: CoroutineContext,
    private val pads: PadLink,
    private val ownPads: PadReports,
    private val loan: PadLoan,
) : ViewModel() {
    private val mutableState = MutableStateFlow(AppState())
    private var starting: Job? = null
    private var asking: Job? = null
    private var wasPlayed = false

    val state: StateFlow<AppState> = mutableState.asStateFlow()
    val linkState: StateFlow<LinkState> = link.state
    val play: StateFlow<PlayState> = link.play
    val gun = TouchGun()

    /** Where the Mac's pads play; null while that is unknown. */
    val padPlace: StateFlow<PadPlace?> = pads.place

    /** There is another Mac to go back to. */
    val canChooseMac: Boolean get() = link.canChoose

    init {
        stream.start()
        viewModelScope.launch { stream.state.collect(::streamChanged) }
        viewModelScope.launch { link.play.collect(::showBill) }
        viewModelScope.launch {
            var revision: String? = null
            link.state.collect { state ->
                if (state !is LinkState.Ready || state.revision == revision) return@collect
                revision = state.revision
                pictures.forget()
            }
        }
    }

    /** While the app is in front. */
    suspend fun followMac() = link.run()

    /** While the app is in front, which the Mac goes by. */
    suspend fun followPads(keys: RemoteKeys) = pads.run { take(it, keys) }

    /** While the app is in front. */
    suspend fun lendPads() = loan.run()

    fun movePads(place: PadPlace) {
        viewModelScope.launch { pads.move(place) }
    }

    private fun take(press: PadPress, keys: RemoteKeys) {
        val state = mutableState.value
        val isPlaying = stream.state.value is StreamState.Playing
        when {
            press == PadPress.MENU -> toggleMenu()
            // The game on the Mac has it already.
            isPlaying && state.menu == null -> Unit
            // A pad could not open the app again, but it may go to another Mac.
            press == PadPress.BACK && !isPlaying && state.isAtHome && !canChooseMac -> Unit
            else -> keys.press(press)
        }
    }

    /** Over a game. */
    fun toggleMenu() {
        if (stream.state.value !is StreamState.Playing) return
        if (mutableState.value.menu == null) openMenu() else closeMenu()
    }

    /** A game or a screen of the Mac has the pads of this device; otherwise they work the app as Android has it. */
    val arePadsTaken: Boolean
        get() = pads.lends.value || stream.state.value is StreamState.Playing && mutableState.value.menu == null

    fun leaveFront() {
        if (stream.state.value is StreamState.Playing) openMenu()
    }

    override fun onCleared() {
        // Waits for its threads, which the main one must not. The scope of this model is over already.
        CoroutineScope(stopping).launch { stream.stop() }
    }

    // MARK: - The library

    fun choose(mac: Mac) = link.choose(mac)
    fun searchAgain() = link.searchAgain()
    fun showMacs() = link.showMacs()
    fun showOnlyLightGunGames(only: Boolean) = mutableState.update { it.copy(onlyLightGunGames = only) }

    fun open(game: Game) {
        mutableState.update { it.copy(game = game, page = null) }
        viewModelScope.launch {
            val answer = link.connection?.get("/game/${game.token}")?.takeIf { it.isOK } ?: return@launch
            mutableState.update { if (it.game == game) it.copy(page = GamePage.parse(answer.text)) else it }
        }
    }

    /** What it says stays while it goes. */
    fun closePage() = mutableState.update { it.copy(game = null) }

    // MARK: - Starting a game

    fun play(players: Int) {
        val game = mutableState.value.game ?: return
        starting?.cancel()
        wasPlayed = false
        mutableState.update { it.copy(isStarting = true, failure = null, bill = null) }
        starting = viewModelScope.launch {
            link.play(game.token, players)
            if (link.play.value == PlayState.Failed("")) return@launch fail(Failure.NoAnswer)
            fail(waitForFailure())
        }
    }

    /** Should it come, it is shown all the same. */
    fun stopWaiting() {
        starting?.cancel()
        mutableState.update { it.copy(isStarting = false) }
    }

    fun dismissNotice() = mutableState.update { it.copy(failure = null, bill = null) }

    /** Cancelled when the game comes. */
    private suspend fun waitForFailure(): Failure {
        var waited = 0L
        while (true) {
            when (val play = link.play.value) {
                is PlayState.Failed -> return Failure.Told(play.reason)
                is PlayState.Copying -> waited = 0 // takes as long as it takes
                PlayState.Idle -> if (waited > ENDED_AFTER_MS) return Failure.EndedRightAway
                else -> if (waited > NOTHING_AFTER_MS) return Failure.NothingArrives
            }
            delay(LOOK_EVERY_MS)
            waited += LOOK_EVERY_MS
        }
    }

    private fun fail(failure: Failure) = mutableState.update { it.copy(isStarting = false, failure = failure) }

    private fun streamChanged(stream: StreamState) {
        link.isResting = stream is StreamState.Playing
        when (stream) {
            is StreamState.Playing -> {
                if (!wasPlayed) begin()
            }
            StreamState.Waiting -> closeMenu()
            StreamState.Failed -> {
                starting?.cancel()
                closeMenu()
                fail(Failure.NoPicture)
            }
        }
    }

    private fun begin() {
        starting?.cancel()
        wasPlayed = true
        gun.isShut = false
        ownPads.isShut = false
        stream.gun = gun.takeIf { mutableState.value.game?.isLightGun == true }
        mutableState.update { it.copy(isStarting = false, failure = null, bill = null) }
    }

    /** The Mac keeps telling the last game's cost, which is shown once. */
    private suspend fun showBill(play: PlayState) {
        if (play !is PlayState.Spent || !wasPlayed) return
        stream.state.first { it !is StreamState.Playing }
        wasPlayed = false
        mutableState.update { it.copy(bill = play.bill) }
    }

    // MARK: - The menu over a game

    fun openMenu() {
        if (mutableState.value.menu != null) return
        hold(true)
        mutableState.update { it.copy(menu = MenuState.Main(null)) }
        ask(posts = false, "/menu") { options -> options?.let(MenuState::Main) }
    }

    fun closeMenu() {
        asking?.cancel()
        mutableState.update { it.copy(menu = null) }
        hold(false)
    }

    fun showMenu(menu: MenuState) = mutableState.update { it.copy(menu = menu) }

    fun saveState() = change("/menu/save")
    fun loadState(state: SavedState) = change("/menu/load/${state.token}")

    /** The choices stay, to try another. */
    fun choose(setting: String, choice: String) = ask(posts = true, "/menu/set/$setting/$choice") {
        if (it == null) MenuState.Says(null, null) else MenuState.Setting(setting, it)
    }

    fun exitGame() = stream.quitGame()

    private fun hold(isHeld: Boolean) {
        stream.isPaused = isHeld
        gun.isShut = isHeld
        ownPads.isShut = isHeld
    }

    private fun change(path: String) {
        showMenu(MenuState.Waits)
        ask(posts = true, path) { MenuState.Says(it?.said, it) }
    }

    /** @param then what to show; null leaves the menu as it is */
    private fun ask(posts: Boolean, path: String, then: (GameOptions?) -> MenuState?) {
        asking?.cancel()
        asking = viewModelScope.launch {
            val connection = link.connection
            val answer = if (posts) connection?.post(path) else connection?.get(path)
            val menu = then(answer?.takeIf { it.isOK }?.let { GameOptions.parse(it.text) }) ?: return@launch
            mutableState.update { if (it.menu == null) it else it.copy(menu = menu) }
        }
    }

    private companion object {
        const val LOOK_EVERY_MS = 100L
        const val ENDED_AFTER_MS = 5_000L
        const val NOTHING_AFTER_MS = 25_000L
    }
}
