package chat.fluffy.fluffychat.widgets

// Wann die Live-Anzeige des Spieltischs steht und was darin steht. Ohne
// Android, damit es sich testen lässt. Auf dem iPhone gelten dieselben Regeln.

private const val MINUTE = 60_000L

/** Nur an einem Tisch, an dem gerade gespielt wird, fängt sie an. */
private const val START_WITHIN = 15 * MINUTE

/** So lange nach der letzten Nachricht am Tisch bleibt sie stehen. */
private const val ENDS_AFTER = 60 * MINUTE

/** Ruht der Tisch so lange, ist der nächste Abend ein neuer. */
private const val NEW_EVENING_AFTER = 180 * MINUTE

private const val MAX_HEROES = 4

/** Wie `StatusEntry.lifeLabels` in lib/presentation/presentation_events.dart. */
private val LIFE_LABELS = setOf("tp", "hp", "lp", "leben", "ausdauer", "health")

/**
 * Was zwischen zwei Aufrufen gemerkt wird. Ob sie läuft, sagt [endsAt] und
 * nicht die Liste der Mitteilungen: Die App räumt mit `cancelAll()` alle weg,
 * auch diese, und beim nächsten Aufruf soll sie wieder dastehen.
 */
data class HomeWidgetTableLive(
    /** Die Adresse des Tisches, zu dem sie gehört. */
    val table: String? = null,
    /** 0: Sie läuft nicht. */
    val endsAt: Long = 0,
    /** Weggewischt; die letzte Nachricht am Tisch, von der wir seitdem wissen. */
    val dismissed: Long? = null,
) {
    val isShown get() = endsAt > 0

    /** Die letzte Nachricht am Tisch, solange sie läuft. */
    val updatedAt get() = endsAt - ENDS_AFTER

    /**
     * Android meldet das Ablaufen der Frist genauso wie das Wegwischen. Was
     * abgelaufen ist, hat niemand weggewischt.
     */
    fun removed(now: Long): HomeWidgetTableLive = when {
        !isShown -> this
        now >= endsAt -> HomeWidgetTableLive()
        else -> HomeWidgetTableLive(dismissed = updatedAt)
    }
}

/** Der nächste Zustand nach [state]; steht er auf [HomeWidgetTableLive.isShown], wird gezeigt. */
fun HomeWidgetSnapshot.tableLive(
    state: HomeWidgetTableLive,
    now: Long,
    isForeground: Boolean,
    isAllowed: Boolean,
): HomeWidgetTableLive {
    val hidden = HomeWidgetTableLive(dismissed = state.dismissed)
    val table = table?.takeIf { loggedIn && privacy != HomeWidgetPrivacy.COUNTS } ?: return hidden
    // Die Zeit kommt vom Server, seine Uhr kann vorgehen.
    val updatedAt = minOf(table.updatedAt, now)
    if (state.dismissed != null && updatedAt - state.dismissed < NEW_EVENING_AFTER) {
        // Mitziehen: Es zählt die Ruhe am Tisch, nicht die Zeit seit dem Wischen.
        return HomeWidgetTableLive(dismissed = maxOf(state.dismissed, updatedAt))
    }
    val isRunning = state.table == table.url && now < state.endsAt
    val isStarting = isForeground && now - updatedAt <= START_WITHIN
    val endsAt = updatedAt + ENDS_AFTER
    return if (isAllowed && now < endsAt && (isRunning || isStarting)) {
        HomeWidgetTableLive(table.url, endsAt)
    } else {
        HomeWidgetTableLive()
    }
}

data class HomeWidgetTableLiveContent(
    /** Leer, wenn der Tisch keinen Namen hat. */
    val title: String,
    /** Wer dran ist und was verlangt wird, sonst was die Spielleitung tut. */
    val status: String?,
    /** Für den Chip in der Statusleiste, dort ist nur Platz für den Namen. */
    val turn: String?,
    val heroes: List<Hero>,
) {
    data class Hero(val text: String, val isLow: Boolean)
}

fun HomeWidgetSnapshot.tableLiveContent(table: HomeWidgetTable): HomeWidgetTableLiveContent {
    val status = statusOf(table)
    return HomeWidgetTableLiveContent(
        title = table.title.ifBlank { strings["table"].orEmpty() },
        status = status?.let { joined(it.text, it.ask) },
        turn = table.spotlight?.who?.takeIf { status?.isTurn == true },
        heroes = table.heroes.filterNot { it.foe }.mapNotNull { hero ->
            val life = hero.life ?: return@mapNotNull null
            HomeWidgetTableLiveContent.Hero(
                joined(hero.name, "${life.label} ${life.value}".trim()), life.low,
            )
        }.take(MAX_HEROES),
    )
}

/** Führt ein Held kein Leben, steht sein erster Wert da. */
private val HomeWidgetHero.life: HomeWidgetHeroValue?
    get() = values.firstOrNull { it.low }
        ?: values.firstOrNull { it.label.trim().lowercase() in LIFE_LABELS }
        ?: values.firstOrNull()

private fun joined(vararg parts: String?) = listOfNotNull(*parts).joinToString(" · ")
