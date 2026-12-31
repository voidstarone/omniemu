package com.omniemu.android.mac

import com.omniemu.android.protocol.PadNews
import com.omniemu.android.protocol.PadPlace
import com.omniemu.android.protocol.PadPress
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Hears what is pressed on the Mac's pads. The Mac answers when there is something to tell, and gives this device the
 * pads for as long as it is asked.
 */
class PadLink(private val connection: () -> MacConnection?) {
    private val mutablePlace = MutableStateFlow<PadPlace?>(null)

    /** Null before the Mac told, or when it is too old to. */
    val place: StateFlow<PadPlace?> = mutablePlace.asStateFlow()

    private val mutableLends = MutableStateFlow(false)

    /** The Mac wants to hear of this device's own pads, see [PadLoan]. */
    val lends: StateFlow<Boolean> = mutableLends.asStateFlow()

    /** Until it is cancelled. */
    suspend fun run(onPress: (PadPress) -> Unit) {
        try {
            while (true) {
                val news = ask()
                mutablePlace.value = news?.place
                mutableLends.value = news?.lends == true
                if (news == null) delay(RETRY_MS) else news.presses.forEach(onPress)
            }
        } finally {
            mutablePlace.value = null
            mutableLends.value = false
        }
    }

    /** The answer to [run]'s question tells how it went. */
    suspend fun move(place: PadPlace) {
        connection()?.post("/pads/${place.word}")
    }

    private suspend fun ask(): PadNews? {
        val known = "place=${place.value?.word.orEmpty()}&lends=${if (lends.value) 1 else 0}"
        return connection()?.get("/pads?$known")?.takeIf { it.isOK }?.let { PadNews.parse(it.text) }
    }

    private companion object {
        const val RETRY_MS = 1_000L
    }
}
