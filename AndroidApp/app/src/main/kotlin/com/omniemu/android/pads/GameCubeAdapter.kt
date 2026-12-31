package com.omniemu.android.pads

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbManager
import android.util.Log
import com.omniemu.android.stream.GameCubeReport
import com.omniemu.android.stream.PadBoard
import com.omniemu.android.stream.PadShakes
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

/** GameCube controllers on Nintendo's USB adapter, which Android does not know as gamepads. */
class GameCubeAdapter(
    private val context: Context,
    private val usb: UsbManager,
    private val board: PadBoard,
    private val motors: PadShakes,
    private val waiting: CoroutineContext,
) {
    /** Until it is cancelled. */
    suspend fun run(): Unit = withContext(waiting) {
        var asked: String? = null
        while (true) {
            val device = usb.deviceList.values.firstOrNull { it.vendorId == VENDOR && it.productId == PRODUCT }
            when {
                device == null -> asked = null
                usb.hasPermission(device) -> follow(device)
                // Once each time it is plugged in.
                asked != device.deviceName -> {
                    asked = device.deviceName
                    askFor(device)
                }
            }
            delay(LOOK_EVERY_MS)
        }
    }

    /** The answer is seen at the next look. */
    private fun askFor(device: UsbDevice) {
        val answer = Intent(ACTION_ANSWERED).setPackage(context.packageName)
        usb.requestPermission(device, PendingIntent.getBroadcast(context, 0, answer, PendingIntent.FLAG_IMMUTABLE))
    }

    private suspend fun follow(device: UsbDevice) {
        val port = device.getInterface(0)
        val ends = List(port.endpointCount, port::getEndpoint)
        val input = ends.firstOrNull { it.direction == UsbConstants.USB_DIR_IN } ?: return
        val output = ends.firstOrNull { it.direction == UsbConstants.USB_DIR_OUT } ?: return
        val connection = usb.openDevice(device) ?: return
        try {
            if (!connection.claimInterface(port, true) || connection.bulkTransfer(output, START, START.size, TIMEOUT_MS) < 0) {
                Log.w(TAG, "The GameCube adapter does not answer")
                return
            }
            read(connection, input, output, device.deviceName)
        } finally {
            connection.bulkTransfer(output, AT_REST, AT_REST.size, TIMEOUT_MS)
            repeat(GameCubeReport.SOCKETS) { board.remove(owner(it)) }
            connection.close()
        }
    }

    private suspend fun read(connection: UsbDeviceConnection, input: UsbEndpoint, output: UsbEndpoint, name: String) {
        val report = GameCubeReport()
        val bytes = ByteArray(GameCubeReport.SIZE)
        var told = AT_REST
        while (true) {
            currentCoroutineContext().ensureActive()
            val shakes = motors.shakes.value
            val wanted = GameCubeReport.shake(List(GameCubeReport.SOCKETS) { shakes[owner(it)] ?: 0 })
            if (!wanted.contentEquals(told)) {
                connection.bulkTransfer(output, wanted, wanted.size, TIMEOUT_MS)
                told = wanted
            }
            val size = connection.bulkTransfer(input, bytes, bytes.size, TIMEOUT_MS)
            // It tells all the time, so silence may mean that it is gone.
            if (size < 0 && name !in usb.deviceList) return
            report.read(bytes, size)?.forEachIndexed { socket, state ->
                if (state == null) board.remove(owner(socket)) else board.put(owner(socket), state)
            }
        }
    }

    private fun owner(socket: Int) = "gamecube $socket"

    private companion object {
        const val TAG = "OmniEmu"
        const val ACTION_ANSWERED = "com.omniemu.android.USB_ANSWERED"
        const val VENDOR = 0x057E
        const val PRODUCT = 0x0337
        const val TIMEOUT_MS = 100
        const val LOOK_EVERY_MS = 1_000L

        /** Has the adapter tell from now on. */
        val START = byteArrayOf(0x13)
        val AT_REST = GameCubeReport.shake(List(GameCubeReport.SOCKETS) { 0 })
    }
}
