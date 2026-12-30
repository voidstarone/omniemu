package com.omniemu.android.ui

import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.omniemu.android.MenuState
import com.omniemu.android.R
import com.omniemu.android.protocol.GameOptions
import com.omniemu.android.protocol.SavedState
import com.omniemu.android.stream.GameStream
import com.omniemu.android.stream.GunButton
import com.omniemu.android.stream.StreamState
import com.omniemu.android.stream.TouchGun

/** The game itself. With a [gun], the screen is shot by touching it. */
@Composable
fun GameView(stream: GameStream, playing: StreamState.Playing, gun: TouchGun?, onMenu: () -> Unit) {
    WholeScreen()
    BackHandler(onBack = onMenu)
    Box(Modifier.fillMaxSize().background(Color.Black), contentAlignment = Alignment.Center) {
        AndroidView(
            factory = { context -> SurfaceView(context).apply { holder.addCallback(StreamSurface(stream)) } },
            modifier = Modifier.aspectRatio(playing.format.width.toFloat() / playing.format.height)
                .let { if (gun != null) it.shootsWith(gun) else it },
        )
        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(12.dp)) {
            if (LocalHasTouch.current) OverlayButton(
                stringResource(R.string.menu), Modifier.align(Alignment.TopStart).clickable(role = Role.Button, onClick = onMenu),
            )
            if (gun != null && LocalHasTouch.current) {
                OverlayButton(stringResource(R.string.gun_start), Modifier.align(Alignment.TopEnd).holds(gun, GunButton.FRONT_BARREL))
                OverlayButton(stringResource(R.string.gun_reload), Modifier.align(Alignment.BottomEnd).holds(gun, GunButton.MAGAZINE))
            }
            if (playing.isSilent) OverlayButton(stringResource(R.string.no_signal), Modifier.align(Alignment.TopCenter))
        }
    }
}

private class StreamSurface(private val stream: GameStream) : SurfaceHolder.Callback {
    override fun surfaceCreated(holder: SurfaceHolder) = stream.showOn(holder.surface)
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit
    override fun surfaceDestroyed(holder: SurfaceHolder) = stream.showOn(null)
}

private fun Modifier.shootsWith(gun: TouchGun) = pointerInput(gun) {
    awaitEachGesture {
        val down = awaitFirstDown()
        gun.aim(down.position.x / size.width, down.position.y / size.height)
        gun.press(GunButton.TRIGGER, true)
        try {
            while (true) {
                val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                gun.aim(change.position.x / size.width, change.position.y / size.height)
                change.consume()
                if (!change.pressed) break
            }
        } finally {
            gun.press(GunButton.TRIGGER, false)
        }
    }
}

private fun Modifier.holds(gun: TouchGun, button: GunButton) = pointerInput(gun, button) {
    awaitEachGesture {
        val down = awaitFirstDown()
        down.consume()
        gun.press(button, true)
        try {
            do {
                val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id }
                change?.consume()
            } while (change?.pressed == true)
        } finally {
            gun.press(button, false)
        }
    }
}

@Composable
private fun OverlayButton(text: String, modifier: Modifier) {
    Box(
        Modifier.clip(CircleShape).then(modifier).background(Color.Black.copy(alpha = 0.45f))
            .padding(horizontal = 20.dp, vertical = 14.dp),
    ) { Label(text, size = 14.sp, weight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.8f), lines = 1) }
}

/** Without the system's bars, and awake. */
@Composable
private fun WholeScreen() {
    val window = LocalActivity.current?.window ?: return
    DisposableEffect(window) {
        val bars = WindowCompat.getInsetsController(window, window.decorView)
        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        bars.hide(WindowInsetsCompat.Type.systemBars())
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            bars.show(WindowInsetsCompat.Type.systemBars())
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }
}

/** What the user can do in the menu. */
class MenuActions(
    val resume: () -> Unit,
    val show: (MenuState) -> Unit,
    val save: () -> Unit,
    val load: (SavedState) -> Unit,
    val choose: (setting: String, choice: String) -> Unit,
    val exit: () -> Unit,
)

@Composable
fun GameMenuView(title: String, menu: MenuState, actions: MenuActions) {
    val main = { options: GameOptions? -> actions.show(MenuState.Main(options)) }
    BackHandler {
        when (menu) {
            is MenuState.Main -> actions.resume()
            is MenuState.States -> main(menu.options)
            is MenuState.Setting -> main(menu.options)
            is MenuState.AsksToLoad -> actions.show(MenuState.States(menu.options))
            is MenuState.Says -> main(menu.options)
            MenuState.Waits -> Unit
        }
    }
    when (menu) {
        is MenuState.Main -> MainMenu(title, menu.options, actions)
        is MenuState.States -> DialogView(
            stringResource(R.string.load_state),
            buttons = menu.options.states.map { state -> DialogButton(state.title) { actions.show(MenuState.AsksToLoad(state, menu.options)) } } +
                DialogButton(stringResource(R.string.back)) { main(menu.options) },
        )
        is MenuState.Setting -> SettingMenu(menu, actions) { main(menu.options) }
        is MenuState.AsksToLoad -> DialogView(
            stringResource(R.string.load_question), stringResource(R.string.load_warning),
            listOf(
                DialogButton(stringResource(R.string.load)) { actions.load(menu.state) },
                DialogButton(stringResource(R.string.cancel)) { actions.show(MenuState.States(menu.options)) },
            ),
        )
        MenuState.Waits -> DialogView(stringResource(R.string.one_moment))
        is MenuState.Says -> DialogView(
            menu.text ?: stringResource(R.string.did_not_work),
            buttons = listOf(DialogButton(stringResource(R.string.ok)) { main(menu.options) }),
        )
    }
}

@Composable
private fun SettingMenu(menu: MenuState.Setting, actions: MenuActions, back: () -> Unit) {
    val setting = menu.options.settings.firstOrNull { it.id == menu.id }
    DialogView(
        setting?.title.orEmpty(),
        buttons = setting?.choices.orEmpty().map { choice ->
            DialogButton(if (choice.isChosen) "✓ ${choice.title}" else choice.title) { actions.choose(menu.id, choice.token) }
        } + DialogButton(stringResource(R.string.back), back),
        chosen = setting?.choices.orEmpty().indexOfFirst { it.isChosen }.coerceAtLeast(0),
    )
}

@Composable
private fun MainMenu(title: String, options: GameOptions?, actions: MenuActions) {
    DialogView(
        title.ifEmpty { stringResource(R.string.paused) },
        if (options?.canUseStates == false) stringResource(R.string.no_states) else null,
        buildList {
            add(DialogButton(stringResource(R.string.resume), actions.resume))
            if (options?.canUseStates == true) {
                add(DialogButton(stringResource(R.string.save_state), actions.save))
                if (options.states.isNotEmpty()) {
                    add(DialogButton(stringResource(R.string.load_state_more)) { actions.show(MenuState.States(options)) })
                }
            }
            options?.settings.orEmpty().forEach { setting ->
                add(DialogButton("${setting.title}: ${setting.value}") { actions.show(MenuState.Setting(setting.id, options!!)) })
            }
            add(DialogButton(stringResource(R.string.exit_game), actions.exit))
        },
    )
}
