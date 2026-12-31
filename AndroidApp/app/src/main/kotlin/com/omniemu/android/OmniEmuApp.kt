package com.omniemu.android

import android.app.Application
import android.hardware.camera2.CameraManager
import android.hardware.display.DisplayManager
import android.hardware.input.InputManager
import android.hardware.usb.UsbManager
import com.omniemu.android.mac.HttpMacConnection
import com.omniemu.android.mac.MacLink
import com.omniemu.android.mac.MacPictures
import com.omniemu.android.mac.PadLink
import com.omniemu.android.mac.PadLoan
import com.omniemu.android.mac.PreferencesMacMemory
import com.omniemu.android.mac.UdpMacFinder
import com.omniemu.android.pads.AndroidPads
import com.omniemu.android.pads.GameCubeAdapter
import com.omniemu.android.pads.PadVibration
import com.omniemu.android.stream.AudioTrackSpeaker
import com.omniemu.android.stream.DeviceCamera
import com.omniemu.android.stream.MediaCodecDecoder
import com.omniemu.android.stream.Pads
import com.omniemu.android.stream.StreamReceiver
import kotlinx.coroutines.Dispatchers

/** Puts the app together: the only place that knows which parts it is made of. */
class OmniEmuApp : Application() {
    private val pads = Pads()

    fun makePads() = AndroidPads(pads, getSystemService(InputManager::class.java))
    fun makeGameCubeAdapter() = GameCubeAdapter(this, getSystemService(UsbManager::class.java), pads, pads, Dispatchers.IO)
    fun makePadVibration() = PadVibration(pads, getSystemService(InputManager::class.java))

    fun makeViewModel(): AppViewModel {
        val offset = BuildConfig.MAC_PORT_OFFSET
        val link = MacLink(
            finder = UdpMacFinder(Dispatchers.IO, UdpMacFinder.PORT + offset, BuildConfig.MAC_HOST.ifEmpty { null }),
            memory = PreferencesMacMemory(this),
            connector = { mac, key -> HttpMacConnection(mac, key, HttpMacConnection.PORT + offset, Dispatchers.IO) },
            disk = Dispatchers.IO,
        )
        val camera = DeviceCamera(this, getSystemService(CameraManager::class.java), getSystemService(DisplayManager::class.java))
        val padLink = PadLink { link.connection }
        return AppViewModel(
            link = link,
            pictures = MacPictures({ link.connection }, Dispatchers.Default),
            stream = StreamReceiver(::MediaCodecDecoder, AudioTrackSpeaker(), camera, pads, pads),
            stopping = Dispatchers.IO,
            camera = camera,
            pads = padLink,
            ownPads = pads,
            loan = PadLoan({ link.connection }, padLink.lends, pads),
        )
    }
}
