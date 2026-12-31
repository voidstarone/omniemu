package com.omniemu.android.mac

import com.omniemu.android.stream.PadReports
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest

/** Tells the Mac what this device's pads do while one of its screens sets controls. */
class PadLoan(
    private val connection: () -> MacConnection?,
    private val isWanted: StateFlow<Boolean>,
    private val pads: PadReports,
) {
    /** Until it is cancelled. */
    suspend fun run(): Unit = isWanted.collectLatest { if (it) lend() }

    private suspend fun lend() {
        var told: String? = null
        var looks = 0
        while (true) {
            val state = pads.all().joinToString(",") { report -> report.joinToString("") { "%02x".format(it) } }
            if (state != told || ++looks >= REPEAT_AFTER_LOOKS) {
                connection()?.post("/pads/held?state=$state")
                told = state
                looks = 0
            }
            delay(LOOK_EVERY_MS)
        }
    }

    private companion object {
        const val LOOK_EVERY_MS = 20L
        const val REPEAT_AFTER_LOOKS = 25
    }
}
