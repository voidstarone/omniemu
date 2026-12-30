package com.omniemu.android

import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.InputMethodManager
import androidx.activity.ComponentActivity
import androidx.core.content.getSystemService
import com.omniemu.android.protocol.PadPress

/** Presses the buttons of a remote. */
fun interface RemoteKeys {
    fun press(press: PadPress)
}

/**
 * Sends keys to the activity's window as an on-screen keyboard does, so that the focus moves as with a remote. Android
 * keeps apps from sending them the way a remote does.
 */
class WindowRemoteKeys(private val activity: ComponentActivity) : RemoteKeys {
    private val view: View = activity.window.decorView
    private val letScreenSleep = Runnable { view.keepScreenOn = false }

    override fun press(press: PadPress) {
        keepAwake()
        // Newer Androids do not take this one from a keyboard.
        if (press == PadPress.BACK) return activity.onBackPressedDispatcher.onBackPressed()
        val code = CODES[press] ?: return
        val keyboard = activity.getSystemService<InputMethodManager>() ?: return
        for (action in listOf(KeyEvent.ACTION_DOWN, KeyEvent.ACTION_UP)) {
            keyboard.dispatchKeyEventFromInputMethod(view, KeyEvent(action, code))
        }
    }

    /** Android does not count these keys as somebody being there. */
    private fun keepAwake() {
        view.keepScreenOn = true
        view.removeCallbacks(letScreenSleep)
        view.postDelayed(letScreenSleep, AWAKE_MS)
    }

    private companion object {
        const val AWAKE_MS = 5 * 60_000L
        val CODES = mapOf(
            PadPress.UP to KeyEvent.KEYCODE_DPAD_UP, PadPress.DOWN to KeyEvent.KEYCODE_DPAD_DOWN,
            PadPress.LEFT to KeyEvent.KEYCODE_DPAD_LEFT, PadPress.RIGHT to KeyEvent.KEYCODE_DPAD_RIGHT,
            PadPress.OK to KeyEvent.KEYCODE_DPAD_CENTER,
        )
    }
}
