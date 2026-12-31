package com.omniemu.android.ui

import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.omniemu.android.AppState
import com.omniemu.android.AppViewModel
import com.omniemu.android.Failure
import com.omniemu.android.R
import com.omniemu.android.mac.LinkState
import com.omniemu.android.mac.Mac
import com.omniemu.android.protocol.Game
import com.omniemu.android.protocol.PlayState
import com.omniemu.android.stream.GameCamera
import com.omniemu.android.stream.StreamState
import kotlinx.coroutines.delay

/** False on a TV, which has a remote. */
val LocalHasTouch = staticCompositionLocalOf { true }

private const val HINT_AFTER_MS = 6_000L

@Composable
fun OmniEmuScreen(model: AppViewModel, leave: () -> Unit) {
    val state by model.state.collectAsStateWithLifecycle()
    val link by model.linkState.collectAsStateWithLifecycle()
    val stream by model.stream.state.collectAsStateWithLifecycle()
    val play by model.play.collectAsStateWithLifecycle()
    val packages = LocalContext.current.packageManager
    val hasTouch = remember { packages.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN) }

    CompositionLocalProvider(
        LocalPictures provides model.pictures,
        LocalHasTouch provides hasTouch,
        LocalRevision provides (link as? LinkState.Ready)?.revision.orEmpty(),
    ) {
        Box(Modifier.fillMaxSize().background(Palette.background)) {
            val playing = stream as? StreamState.Playing
            // The shelves stay behind the game, where they were.
            Box(Modifier.closedToRemote(playing != null || state.isStarting || state.failure != null || state.bill != null)) {
                (link as? LinkState.Ready)?.let { HomeView(it, state, model, leave) }
            }
            CameraQuestion(model.camera)
            if (playing != null) {
                GameView(model.stream, playing, model.gun.takeIf { state.game?.isLightGun == true }, model::openMenu)
                state.menu?.let {
                    val actions = MenuActions(model::closeMenu, model::showMenu, model::saveState, model::loadState, model::choose, model::exitGame)
                    GameMenuView(state.game?.title.orEmpty(), it, actions)
                }
            } else {
                LinkDialog(link, model::choose, model::searchAgain)
                GameDialog(state, play, model)
            }
        }
    }
}

/** Android asks the user, the first time a game looks through the camera. */
@Composable
private fun CameraQuestion(camera: GameCamera) {
    val asks by camera.asksUser.collectAsStateWithLifecycle()
    val question = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission(), camera::answer)
    LaunchedEffect(asks) { if (asks) question.launch(Manifest.permission.CAMERA) }
}

/** Something is in front of it. */
@Composable
private fun Modifier.closedToRemote(isClosed: Boolean): Modifier {
    val current = rememberUpdatedState(isClosed)
    return focusProperties { onEnter = { if (current.value) cancelFocusChange() } }.focusGroup()
}

@Composable
private fun HomeView(link: LinkState.Ready, state: AppState, model: AppViewModel, leave: () -> Unit) {
    // Stays until its cover is back on the shelf.
    var shown by remember { mutableStateOf<Game?>(null) }
    var from by remember { mutableStateOf<Origin?>(null) }
    LaunchedEffect(state.game) { state.game?.let { shown = it } }
    val padPlace by model.padPlace.collectAsStateWithLifecycle()
    BackHandler { if (model.canChooseMac) model.searchAgain() else leave() }

    ShelvesView(
        link.library, state.onlyLightGunGames,
        modifier = Modifier.closedToRemote(shown != null),
        hidden = shown, onFilter = model::showOnlyLightGunGames,
        padPlace = padPlace, onPads = model::movePads,
        onOpen = { game, place ->
            from = place
            model.open(game)
        },
    )
    // A remote goes on where it was.
    LaunchedEffect(shown) { if (shown == null) from?.focus?.requestFocus() }
    shown?.let { game ->
        key(game) {
            GamePageView(
                game, state.page, from?.bounds ?: Rect.Zero, isOpen = state.game == game,
                onPlay = model::play, onBack = model::closePage, onClosed = { shown = null },
            )
        }
    }
}

@Composable
private fun LinkDialog(link: LinkState, onChoose: (Mac) -> Unit, onSearch: () -> Unit) {
    val searchAgain = DialogButton(stringResource(R.string.search_again), onSearch)
    when (link) {
        LinkState.Searching -> {
            var isLong by remember { mutableStateOf(false) }
            LaunchedEffect(Unit) {
                delay(HINT_AFTER_MS)
                isLong = true
            }
            DialogView(stringResource(R.string.searching), if (isLong) stringResource(R.string.searching_hint) else null)
        }
        is LinkState.Choosing -> DialogView(
            stringResource(R.string.choose_mac),
            buttons = link.macs.map { mac -> DialogButton(mac.name) { onChoose(mac) } } + searchAgain,
            chosen = link.macs.indexOfFirst { it.id == link.lastMac }.coerceAtLeast(0),
        )
        is LinkState.Connecting -> DialogView(stringResource(R.string.connecting))
        is LinkState.Asking -> DialogView(
            stringResource(R.string.allow_title), stringResource(R.string.allow_text, link.mac.name, link.code),
        )
        is LinkState.Refused -> DialogView(
            stringResource(R.string.refused_title), stringResource(R.string.refused_text, link.mac.name), listOf(searchAgain),
        )
        is LinkState.Ready -> Unit
    }
}

@Composable
private fun GameDialog(state: AppState, play: PlayState, model: AppViewModel) {
    val ok = listOf(DialogButton(stringResource(R.string.ok), model::dismissNotice))
    if (state.isStarting) {
        BackHandler(onBack = model::stopWaiting)
        DialogView(
            state.game?.title.orEmpty(),
            if (play is PlayState.Copying) stringResource(R.string.copying, play.percent) else stringResource(R.string.starting),
        )
    } else if (state.failure != null) {
        BackHandler(onBack = model::dismissNotice)
        DialogView(stringResource(R.string.failed_title), failureText(state.failure), ok)
    } else if (state.bill != null) {
        BackHandler(onBack = model::dismissNotice)
        DialogView(stringResource(R.string.game_over), state.bill, ok)
    }
}

@Composable
private fun failureText(failure: Failure) = when (failure) {
    is Failure.Told -> failure.reason
    Failure.EndedRightAway -> stringResource(R.string.failed_ended)
    Failure.NothingArrives -> stringResource(R.string.failed_nothing)
    Failure.NoAnswer -> stringResource(R.string.failed_no_answer)
    Failure.NoPicture -> stringResource(R.string.failed_picture)
}
