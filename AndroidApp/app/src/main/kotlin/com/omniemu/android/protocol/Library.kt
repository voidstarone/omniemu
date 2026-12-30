package com.omniemu.android.protocol

/** What the Mac tells: lines with tabs between their fields. TVLibrary.swift in OmniEmu writes them. */
internal fun lines(text: String): Sequence<List<String>> =
    text.lineSequence().filter { it.isNotEmpty() }.map { it.split('\t') }

data class Game(
    val token: String,
    val title: String,
    val year: String,
    val isLightGun: Boolean,
    val isFavorite: Boolean,
)

/** @property isRecent wide cards instead of covers */
data class Shelf(val title: String, val isRecent: Boolean, val games: List<Game>)

data class Library(val shelves: List<Shelf>) {
    val hasLightGunGames: Boolean get() = shelves.any { shelf -> shelf.games.any(Game::isLightGun) }

    fun onlyLightGunGames() = Library(
        shelves.map { it.copy(games = it.games.filter(Game::isLightGun)) }.filter { it.games.isNotEmpty() },
    )

    companion object {
        private const val FORMAT = "1"

        /** Null if it is no library, or one of a format this app does not know. */
        fun parse(text: String): Library? {
            val lines = lines(text).toList()
            if (lines.firstOrNull() != listOf("omniemu", FORMAT)) return null
            val shelves = mutableListOf<Shelf>()
            for (fields in lines.drop(1)) {
                when {
                    fields.size == 3 && fields[0] == "shelf" -> shelves += Shelf(fields[2], fields[1] == "recent", emptyList())
                    fields.size == 5 && fields[0] == "game" && shelves.isNotEmpty() -> {
                        val game = Game(fields[1], fields[3], fields[4], 'g' in fields[2], 'f' in fields[2])
                        shelves[shelves.lastIndex] = shelves.last().let { it.copy(games = it.games + game) }
                    }
                }
            }
            return Library(shelves)
        }
    }
}

/**
 * What a game's page says.
 * @property buttons the second starts the game for two at linked boards
 */
data class GamePage(val buttons: List<String>, val facts: List<List<String>>, val summary: String?) {
    companion object {
        fun parse(text: String): GamePage {
            val lines = lines(text).toList()
            val facts = lines.filter { it.size == 3 && it[0] == "fact" }.groupBy({ it[1] }, { it[2] })
            return GamePage(
                buttons = lines.filter { it.size == 2 && it[0] == "button" }.map { it[1] },
                facts = facts.toSortedMap().values.toList(),
                summary = lines.firstOrNull { it.size == 2 && it[0] == "summary" }?.get(1),
            )
        }
    }
}

data class SavedState(val token: String, val title: String)

data class SettingChoice(val token: String, val title: String, val isChosen: Boolean)

/**
 * Something about the running game that can be changed. The Mac knows what it is and does.
 * @property value what it is now, in words
 */
data class GameSetting(val id: String, val title: String, val value: String, val choices: List<SettingChoice>)

/** What the menu over a running game offers. */
data class GameOptions(
    val canUseStates: Boolean,
    val states: List<SavedState>,
    val said: String?,
    val settings: List<GameSetting> = emptyList(),
) {
    companion object {
        fun parse(text: String): GameOptions {
            val lines = lines(text).toList()
            return GameOptions(
                canUseStates = listOf("states", "usable") in lines,
                states = lines.filter { it.size == 3 && it[0] == "state" }.map { SavedState(it[1], it[2]) },
                said = lines.firstOrNull { it.size == 2 && it[0] == "said" }?.get(1),
                settings = lines.filter { it.size == 4 && it[0] == "setting" }.map { (_, id, title, value) ->
                    val choices = lines.filter { it.size == 5 && it[0] == "choice" && it[1] == id }
                    GameSetting(id, title, value, choices.map { SettingChoice(it[2], it[3], it[4] == "1") })
                },
            )
        }
    }
}

/** How the game this device started is doing on the Mac. */
sealed interface PlayState {
    data object Idle : PlayState
    data class Copying(val percent: Int) : PlayState
    data object Starting : PlayState
    data object Playing : PlayState
    data class Failed(val reason: String) : PlayState

    /** The game is over; how many coins were put in. */
    data class Spent(val bill: String) : PlayState

    companion object {
        /** @param fields of a line that starts with "play" */
        fun parse(fields: List<String>): PlayState {
            val detail = fields.getOrElse(2) { "" }
            return when (fields.getOrNull(1)) {
                "copying" -> Copying(detail.toIntOrNull() ?: 0)
                "starting" -> Starting
                "playing" -> Playing
                "failed" -> Failed(detail)
                "spent" -> Spent(detail)
                else -> Idle
            }
        }
    }
}

data class MacStatus(val revision: String, val play: PlayState) {
    companion object {
        fun parse(text: String): MacStatus {
            val lines = lines(text).toList()
            return MacStatus(
                revision = lines.firstOrNull { it[0] == "revision" }?.getOrNull(1).orEmpty(),
                play = PlayState.parse(lines.firstOrNull { it[0] == "play" }.orEmpty()),
            )
        }
    }
}
