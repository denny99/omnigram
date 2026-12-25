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
