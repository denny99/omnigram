package chat.fluffy.fluffychat.widgets

// Was ein Widget aus dem Snapshot nimmt. Ohne Android, damit es sich testen lässt.

const val HOME_WIDGET_FILTER_ALL = "all"
const val HOME_WIDGET_FILTER_UNREAD = "unread"

/** Der Filter [id]; gibt es ihn nicht mehr, gilt „Alle“. */
fun HomeWidgetSnapshot.filter(id: String?): HomeWidgetFilter =
    filters.firstOrNull { it.id == id }
        ?: filters.firstOrNull { it.id == HOME_WIDGET_FILTER_ALL }
        ?: HomeWidgetFilter(HOME_WIDGET_FILTER_ALL, strings["chats"].orEmpty())

fun HomeWidgetSnapshot.chatsIn(filter: HomeWidgetFilter): List<HomeWidgetRow> = when (filter.id) {
    HOME_WIDGET_FILTER_ALL -> chats
    HOME_WIDGET_FILTER_UNREAD -> chats.filter { it.unread > 0 }
    else -> chats.filter { filter.id in it.filters }
}

/**
 * Wie viele Chats darin ungelesen sind. Je Filter stehen nur die neuesten im
 * Snapshot; für „Alle“ und „Ungelesen“ gibt es deshalb die genaue Zahl.
 */
fun HomeWidgetSnapshot.unreadIn(filter: HomeWidgetFilter): Int = when (filter.id) {
    HOME_WIDGET_FILTER_ALL, HOME_WIDGET_FILTER_UNREAD -> unreadChats
    else -> chatsIn(filter).count { it.unread > 0 }
}

/**
 * Die mit [ids] gewählten Einträge in dieser Reihenfolge, ohne Auswahl alle.
 * Für Verschwundene rückt niemand nach.
 */
fun <T> List<T>.chosen(ids: List<String>, idOf: (T) -> String): List<T> {
    if (ids.isEmpty()) return this
    val byId = associateBy(idOf)
    return ids.mapNotNull { byId[it] }
}

/** Der ungelesene Chat, wenn es genau einer ist. */
fun HomeWidgetSnapshot.onlyUnread(): HomeWidgetRow? {
    if (unreadChats != 1) return null
    val unread = chats.filter { it.unread > 0 }
    // Pushes in stumme Chats erhöhen die Zeile, zählen aber nicht mit.
    return unread.singleOrNull() ?: unread.singleOrNull { !it.muted || it.mention }
}

/** Reihenfolge wie im Widget: Getrennte zuerst. [text] ist der Schlüssel in den Texten. */
enum class HomeWidgetNetworkState(val text: String) {
    DISCONNECTED("disconnected"), UNKNOWN("unknown"), CONNECTED("connected")
}

/** Was nie geprüft wurde, ist unbekannt, egal was dabeisteht. */
val HomeWidgetNetwork.shownState: HomeWidgetNetworkState
    get() = HomeWidgetNetworkState.entries.firstOrNull { it.text == state && checkedAt != null }
        ?: HomeWidgetNetworkState.UNKNOWN

/** Unbekannt heißt nicht verbunden, und ohne Netze gibt es nichts zu melden. */
fun List<HomeWidgetNetwork>.allConnected(): Boolean =
    isNotEmpty() && all { it.shownState == HomeWidgetNetworkState.CONNECTED }

/** Im Snapshot stehen auch Freunde, die nicht spielen. */
val HomeWidgetGaming.playing: List<HomeWidgetFriend>
    get() = friends.filter { !it.game.isNullOrBlank() }

/** Nur TeamSpeak: Kein Inhalt aus einem Chat darf eine beliebige App öffnen. */
fun isTeamspeakLink(url: String?): Boolean = url?.startsWith("ts3server://") == true

const val HOME_WIDGET_TABLES_ALL = "all"

/** So lange nach der letzten Nachricht am Tisch läuft der Spielabend noch. */
private const val EVENING = 60 * 60_000L

/** Was das Widget „Spieltisch“ zeigt. */
sealed interface HomeWidgetTableView {
    /** [text] ist der Schlüssel in den Texten. */
    data class Message(val text: String) : HomeWidgetTableView
    data class Detail(val table: HomeWidgetTable) : HomeWidgetTableView
    data class Overview(val tables: List<HomeWidgetTable>) : HomeWidgetTableView
}

/** [choice] ist die ID der gewählten Runde, null oder [HOME_WIDGET_TABLES_ALL] heißt alle. */
fun HomeWidgetSnapshot.tableView(choice: String?, now: Long): HomeWidgetTableView {
    if (privacy == HomeWidgetPrivacy.COUNTS) return HomeWidgetTableView.Message("hidden")
    if (choice != null && choice != HOME_WIDGET_TABLES_ALL) {
        // Für eine verschwundene Runde rückt keine andere nach.
        return tables.firstOrNull { it.id == choice }?.let { HomeWidgetTableView.Detail(it) }
            ?: HomeWidgetTableView.Message("gone")
    }
    // Auch wenn anderswo gerade jemand geschrieben hat: Der laufende Abend geht vor.
    val shown = tables.firstOrNull { it.isPlaying(now) } ?: tables.singleOrNull()
    return when {
        shown != null -> HomeWidgetTableView.Detail(shown)
        tables.isEmpty() -> HomeWidgetTableView.Message("noTable")
        else -> HomeWidgetTableView.Overview(tables)
    }
}

private fun HomeWidgetTable.isPlaying(now: Long): Boolean =
    kind == HomeWidgetTableKind.STAGE && now - updatedAt <= EVENING &&
        (heroes.isNotEmpty() || !spotlight?.who.isNullOrBlank())

fun HomeWidgetSnapshot.titleOf(table: HomeWidgetTable): String =
    table.title.ifBlank { strings["table"].orEmpty() }

/** Das Wichtigste einer Runde für ihre Zeile in der Übersicht. */
data class HomeWidgetTableSummary(val text: String, val isOffer: Boolean = false)

/** null, wenn es nichts zu sagen gibt oder nichts gezeigt werden darf. */
fun HomeWidgetSnapshot.summaryOf(table: HomeWidgetTable): HomeWidgetTableSummary? {
    val status = detailStatusOf(table)?.let { listOfNotNull(it.text, it.ask).joinToString(" · ") }
    val text = status ?: table.line ?: table.scene ?: return null
    return HomeWidgetTableSummary(text, isOffer = table.offer != null)
}

/** Was am Tisch los ist; [ask] ist der Wurf, um den es geht. */
data class HomeWidgetTableStatus(val text: String, val ask: String? = null, val isTurn: Boolean = false)

/** Pausiert geht vor wie auf der Bühne der App; null, wenn gerade nichts ist. */
fun HomeWidgetSnapshot.statusOf(table: HomeWidgetTable): HomeWidgetTableStatus? {
    if (table.paused) return strings["tablePaused"]?.let { HomeWidgetTableStatus(it) }
    val spotlight = table.spotlight?.takeIf { it.who.isNotBlank() }
    if (spotlight != null) {
        val text = strings["turn"]?.replace("{name}", spotlight.who) ?: spotlight.who
        return HomeWidgetTableStatus(text, spotlight.ask?.takeIf { it.isNotBlank() }, isTurn = true)
    }
    return strings["doing.${table.doing}"]?.let { HomeWidgetTableStatus(it) }
}

/** Was im Detail oben steht: Eine Wahl, die wartet, fällt auf wie „ist dran“. */
fun HomeWidgetSnapshot.detailStatusOf(table: HomeWidgetTable): HomeWidgetTableStatus? {
    val offer = strings["offer"]?.takeIf { table.offer != null } ?: return statusOf(table)
    return HomeWidgetTableStatus(offer, isTurn = true)
}

/** Höchstens [max] Werte in ihrer Reihenfolge, niedriges Leben ist immer dabei. */
fun HomeWidgetHero.shownValues(max: Int): List<HomeWidgetHeroValue> {
    val shown = values.sortedByDescending { it.low }.take(max)
    return values.filter { value -> shown.any { it === value } }
}

/** Der Stand des Hauses; null auch, wenn nichts darin steht. */
val HomeWidgetHome.knownStatus: HomeWidgetHomeStatus?
    get() = status?.takeUnless {
        it.pvWatts == null && it.batteryPercent == null && it.climate.isEmpty() &&
            it.lightsOn.isEmpty() && it.coversOpen.isEmpty() && it.exposed.isEmpty()
    }
