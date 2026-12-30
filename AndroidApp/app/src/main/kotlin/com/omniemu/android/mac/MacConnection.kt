package com.omniemu.android.mac

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.withContext

/** @property status of HTTP; 0 when the Mac did not answer */
class MacAnswer(val status: Int, val body: ByteArray) {
    val isOK get() = status == 200
    val text get() = body.decodeToString()

    companion object {
        val NONE = MacAnswer(0, ByteArray(0))
    }
}

/** Asks one Mac. */
interface MacConnection {
    suspend fun get(path: String): MacAnswer
    suspend fun post(path: String): MacAnswer
}

fun interface MacConnector {
    fun connect(mac: Mac, key: MacKey): MacConnection
}

class HttpMacConnection(
    private val mac: Mac,
    private val key: MacKey,
    private val port: Int,
    private val context: CoroutineContext,
) : MacConnection {
    override suspend fun get(path: String) = ask("GET", path)
    override suspend fun post(path: String) = ask("POST", path)

    private suspend fun ask(method: String, path: String): MacAnswer = withContext(context) {
        val connection = URL("http", mac.address.hostAddress, port, path).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = CONNECT_MS
            connection.readTimeout = READ_MS
            connection.useCaches = false
            connection.setRequestProperty("X-OmniEmu-Key", key.text)
            val status = connection.responseCode
            val body = (if (status < 400) connection.inputStream else connection.errorStream)?.use { it.readBytes() }
            MacAnswer(status, body ?: ByteArray(0))
        } catch (_: IOException) {
            MacAnswer.NONE
        } finally {
            connection.disconnect()
        }
    }

    companion object {
        const val PORT = 48111
        private const val CONNECT_MS = 3_000
        private const val READ_MS = 10_000
    }
}
