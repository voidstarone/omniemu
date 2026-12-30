package com.omniemu.android.mac

import android.content.Context
import androidx.core.content.edit
import java.math.BigInteger
import java.security.SecureRandom

/** What this device remembers of the Macs it was let into. Reads from disk: not for the main thread. */
interface MacMemory {
    var lastMac: String?

    /** The secret this device is known by on the Mac; made the first time. */
    fun key(macId: String): MacKey
}

@JvmInline
value class MacKey(val text: String) {
    /** Four digits that the Mac shows too when it asks its user. */
    val code: String get() = (text.take(6).toInt(16) % 10_000).toString().padStart(4, '0')

    companion object {
        private const val BYTES = 16
        fun random(): MacKey {
            val bytes = ByteArray(BYTES).also(SecureRandom()::nextBytes)
            return MacKey(BigInteger(1, bytes).toString(16).padStart(BYTES * 2, '0'))
        }
    }
}

class PreferencesMacMemory(context: Context) : MacMemory {
    private val preferences by lazy { context.getSharedPreferences("macs", Context.MODE_PRIVATE) }

    override var lastMac: String?
        get() = preferences.getString(LAST, null)
        set(value) = preferences.edit { putString(LAST, value) }

    override fun key(macId: String): MacKey {
        val name = "key $macId"
        preferences.getString(name, null)?.let { return MacKey(it) }
        return MacKey.random().also { key -> preferences.edit { putString(name, key.text) } }
    }

    private companion object {
        const val LAST = "last"
    }
}
