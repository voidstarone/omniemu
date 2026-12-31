package com.omniemu.android.stream

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.ImageFormat
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.CameraAccessException
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.display.DisplayManager
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.util.Size
import android.view.Display
import android.view.Surface
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs
import kotlinx.coroutines.flow.MutableStateFlow

/** A webcam plugged into the TV, or the camera of a phone or tablet that looks at its user. */
class DeviceCamera(
    private val context: Context,
    private val cameras: CameraManager,
    private val displays: DisplayManager,
) : GameCamera {
    override val asksUser = MutableStateFlow(false)
    private val latest = AtomicReference<ByteArray?>()

    @Volatile
    private var wasRefused = false

    /** Everything below belongs to it. */
    private val handler by lazy { Handler(HandlerThread("Camera").apply { start() }.looper) }
    private var isWanted = false
    private var isOpening = false
    private var device: CameraDevice? = null
    private var reader: ImageReader? = null

    private val isAllowed get() = context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    override val isThere: Boolean
        get() = (isAllowed || !wasRefused) && try {
            cameras.cameraIdList.isNotEmpty()
        } catch (e: CameraAccessException) {
            Log.w(TAG, "No camera", e)
            false
        }

    override fun answer(isAllowed: Boolean) {
        wasRefused = !isAllowed
        asksUser.value = false
        handler.post { open() }
    }

    override fun start() {
        handler.post {
            isWanted = true
            open()
        }
    }

    override fun stop() {
        asksUser.value = false
        handler.post {
            isWanted = false
            close()
        }
    }

    override fun takeImage(): ByteArray? = latest.getAndSet(null)

    // MARK: - On the handler

    // Checked just before, by a name of its own.
    @SuppressLint("MissingPermission")
    private fun open() {
        if (!isWanted || isOpening || device != null) return
        if (!isAllowed) {
            asksUser.value = !wasRefused
            return
        }
        try {
            val id = cameras.cameraIdList.minByOrNull { rank(cameras.getCameraCharacteristics(it)) } ?: return
            isOpening = true
            cameras.openCamera(id, Opened(cameras.getCameraCharacteristics(id)), handler)
        } catch (e: CameraAccessException) {
            fail(e)
        } catch (e: IllegalArgumentException) {
            fail(e) // unplugged meanwhile
        }
    }

    private fun rank(camera: CameraCharacteristics) = when (camera[CameraCharacteristics.LENS_FACING]) {
        CameraCharacteristics.LENS_FACING_EXTERNAL -> 0
        CameraCharacteristics.LENS_FACING_FRONT -> 1
        else -> 2
    }

    private inner class Opened(private val traits: CameraCharacteristics) : CameraDevice.StateCallback() {
        override fun onOpened(camera: CameraDevice) {
            isOpening = false
            device = camera
            if (isWanted) look(camera, traits) else close()
        }

        override fun onDisconnected(camera: CameraDevice) = gone(camera)

        override fun onError(camera: CameraDevice, error: Int) {
            Log.w(TAG, "The camera failed: $error")
            gone(camera)
        }

        private fun gone(camera: CameraDevice) {
            isOpening = false
            device = camera
            close()
        }
    }

    @Suppress("DEPRECATION") // its successor needs Android 9's executors and does the same
    private fun look(camera: CameraDevice, traits: CameraCharacteristics) {
        val sizes = traits[CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP]?.getOutputSizes(ImageFormat.YUV_420_888)
        val size = sizes?.minByOrNull { abs(it.width * it.height - PIXELS) } ?: Size(WIDTH, HEIGHT)
        val turn = turn(traits)
        val reader = ImageReader.newInstance(size.width, size.height, ImageFormat.YUV_420_888, IMAGES)
        this.reader = reader
        reader.setOnImageAvailableListener({ source -> source.acquireLatestImage()?.use { keep(it, turn) } }, handler)
        try {
            val request = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply { addTarget(reader.surface) }.build()
            camera.createCaptureSession(listOf(reader.surface), object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(session: CameraCaptureSession) {
                    try {
                        if (device === camera) session.setRepeatingRequest(request, null, handler)
                    } catch (e: CameraAccessException) {
                        fail(e)
                    } catch (e: IllegalStateException) {
                        fail(e)
                    }
                }

                override fun onConfigureFailed(session: CameraCaptureSession) = fail(null)
            }, handler)
        } catch (e: CameraAccessException) {
            fail(e)
        }
    }

    /** How far the picture has to be turned to stand upright on the screen. */
    private fun turn(traits: CameraCharacteristics): Int {
        val sensor = traits[CameraCharacteristics.SENSOR_ORIENTATION] ?: 0
        val screen = when (displays.getDisplay(Display.DEFAULT_DISPLAY)?.rotation) {
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
        return when (traits[CameraCharacteristics.LENS_FACING]) {
            CameraCharacteristics.LENS_FACING_FRONT -> sensor + screen
            CameraCharacteristics.LENS_FACING_BACK -> sensor - screen
            else -> sensor
        }
    }

    private fun keep(image: Image, turn: Int) {
        val picture = image.nv21().turned(turn)
        val out = ByteArrayOutputStream()
        YuvImage(picture.bytes, ImageFormat.NV21, picture.width, picture.height, null)
            .compressToJpeg(Rect(0, 0, picture.width, picture.height), QUALITY, out)
        if (isWanted) latest.set(out.toByteArray())
    }

    private fun Image.nv21(): Nv21 {
        val out = ByteArray(width * height * 3 / 2)
        var at = 0
        for ((plane, step, start) in listOf(Triple(planes[0], 1, 0), Triple(planes[2], 2, 0), Triple(planes[1], 2, 1))) {
            val (wide, high) = width / step to height / step
            val row = ByteArray((wide - 1) * plane.pixelStride + 1)
            if (step == 2) at = width * height + start
            for (y in 0 until high) {
                plane.buffer.position(y * plane.rowStride)
                plane.buffer.get(row)
                for (x in 0 until wide) {
                    out[at] = row[x * plane.pixelStride]
                    at += step
                }
            }
        }
        return Nv21(width, height, out)
    }

    private fun fail(e: Exception?) {
        Log.w(TAG, "Cannot look through the camera", e)
        isOpening = false
        close()
    }

    private fun close() {
        device?.close()
        device = null
        reader?.close()
        reader = null
        latest.set(null)
    }

    private companion object {
        const val TAG = "OmniEmu"

        /** Consoles' cameras see no more. */
        const val WIDTH = 640
        const val HEIGHT = 480
        const val PIXELS = WIDTH * HEIGHT
        const val IMAGES = 3
        const val QUALITY = 75
    }
}
