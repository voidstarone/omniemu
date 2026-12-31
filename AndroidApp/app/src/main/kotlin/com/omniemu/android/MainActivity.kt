package com.omniemu.android

import android.graphics.Color
import android.os.Bundle
import android.view.KeyEvent
import android.view.MotionEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.omniemu.android.ui.OmniEmuScreen
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private val model: AppViewModel by viewModels {
        viewModelFactory { initializer { (application as OmniEmuApp).makeViewModel() } }
    }

    private val pads by lazy { (application as OmniEmuApp).makePads() }
    private val gameCube by lazy { (application as OmniEmuApp).makeGameCubeAdapter() }
    private val vibration by lazy { (application as OmniEmuApp).makePadVibration() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val bars = SystemBarStyle.dark(Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                launch { model.followMac() }
                launch { model.followPads(WindowRemoteKeys(this@MainActivity)) }
                launch { model.lendPads() }
                launch { gameCube.run() }
                launch { vibration.run() }
            }
        }
        setContent { OmniEmuScreen(model, leave = ::finish) }
    }

    override fun onStart() {
        super.onStart()
        pads.start()
    }

    /** The board hears of everything, so that it also knows when a button is let go; the app does so only while nobody else has them. */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_BUTTON_MODE) {
            if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) model.toggleMenu()
            return true
        }
        val isPads = pads.take(event)
        return isPads && model.arePadsTaken || super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        val isPads = pads.take(event)
        return isPads && model.arePadsTaken || super.dispatchGenericMotionEvent(event)
    }

    override fun onStop() {
        super.onStop()
        pads.stop()
        if (!isChangingConfigurations) model.leaveFront()
    }
}
