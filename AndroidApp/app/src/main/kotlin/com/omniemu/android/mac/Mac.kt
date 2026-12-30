package com.omniemu.android.mac

import com.omniemu.android.protocol.lines
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

data class Mac(val id: String, val name: String, val address: InetAddress) {
    companion object {
        /** From what a Mac answers. */
        fun parse(answer: String, from: InetAddress): Mac? {
            val fields = lines(answer).firstOrNull() ?: return null
            if (fields.size != 4 || fields[0] != "OmniEmu!" || fields[1] != "1" || fields[2].isEmpty()) return null
            return Mac(fields[2], fields[3], from)
        }
    }
}

/** Finds the Macs on the network that run OmniEmu and let screens in. */
fun interface MacFinder {
    suspend fun find(): List<Mac>
}

/** Asks everyone on the network. */
class UdpMacFinder(
    private val context: CoroutineContext,
    private val port: Int = PORT,
    /** Asked too, for networks that do not carry questions to everyone. */
    private val knownHost: String? = null,
) : MacFinder {
    override suspend fun find(): List<Mac> = withContext(context) {
        val macs = linkedMapOf<String, Mac>()
        try {
            DatagramSocket().use { socket ->
                socket.broadcast = true
                socket.soTimeout = 50
                val addresses = everyone() + listOfNotNull(knownHost?.let(InetAddress::getByName))
                val start = System.nanoTime()
                var asked = 0
                while (true) {
                    ensureActive()
                    val passed = (System.nanoTime() - start) / 1_000_000
                    if (passed >= WAIT_MS) break
                    // Three times, as Wi-Fi loses some.
                    if (passed >= asked * WAIT_MS / 3) {
                        ask(socket, addresses)
                        asked++
                    }
                    // One that answers from two addresses counts once.
                    hear(socket)?.let { macs.putIfAbsent(it.id, it) }
                }
            }
        } catch (_: IOException) {
            // No network. It is tried again.
        }
        macs.values.toList()
    }

    private fun everyone(): List<InetAddress> = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        .filter { it.isUp && !it.isLoopback }
        .flatMap { network -> network.interfaceAddresses.mapNotNull { it.broadcast } }

    private fun ask(socket: DatagramSocket, addresses: List<InetAddress>) {
        for (address in addresses) {
            try {
                socket.send(DatagramPacket(QUESTION, QUESTION.size, address, port))
            } catch (_: IOException) {
                // Another network may work.
            }
        }
    }

    private fun hear(socket: DatagramSocket): Mac? {
        val answer = DatagramPacket(ByteArray(256), 256)
        return try {
            socket.receive(answer)
            Mac.parse(String(answer.data, 0, answer.length), answer.address)
        } catch (_: SocketTimeoutException) {
            null
        }
    }

    companion object {
        const val PORT = 48112
        private const val WAIT_MS = 1200L
        private val QUESTION = "OmniEmu?".toByteArray()
    }
}
