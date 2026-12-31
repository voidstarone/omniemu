package com.omniemu.android.protocol

/** Where the Mac's pads play. */
enum class PadPlace(val word: String) {
    MAC("mac"), TV("tv");

    companion object {
        fun of(word: String?) = entries.firstOrNull { it.word == word }
    }
}

/** What was pressed on one of them. */
enum class PadPress(private val word: String) {
    UP("up"), DOWN("down"), LEFT("left"), RIGHT("right"), OK("ok"), BACK("back"),

    /** Opens and closes the menu over a game. */
    MENU("menu");

    companion object {
        fun of(word: String) = entries.firstOrNull { it.word == word }
    }
}

/** What the Mac tells of its pads. TVPads.swift in OmniEmu writes it. */
data class PadNews(
    val place: PadPlace,
    val presses: List<PadPress>,
    /** One of its screens sets controls and wants to hear of this device's pads. */
    val lends: Boolean = false,
) {
    companion object {
        /** Null if it says nothing of pads. */
        fun parse(text: String): PadNews? {
            val lines = lines(text).toList()
            val place = PadPlace.of(lines.firstOrNull { it[0] == "pads" }?.getOrNull(1)) ?: return null
            val presses = lines.filter { it.size == 2 && it[0] == "press" }.mapNotNull { PadPress.of(it[1]) }
            return PadNews(place, presses, lends = lines.any { it[0] == "lend" })
        }
    }
}
