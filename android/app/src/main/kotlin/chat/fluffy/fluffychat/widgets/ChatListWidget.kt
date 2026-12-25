package chat.fluffy.fluffychat.widgets

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.layout.Column
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import chat.fluffy.fluffychat.R

class ChatListWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = ChatListWidget()
}

/** Die neuesten Chats eines Filters zum Scrollen. */
class ChatListWidget : HomeWidget<ChatListWidget.Chats>() {
    data class Chats(val filter: HomeWidgetFilter, val rows: List<HomeWidgetRowItem>)

    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE))

    override fun options(context: Context, snapshot: HomeWidgetSnapshot) = HomeWidgetOptions(
        title = R.string.home_widget_chats_name,
        hint = R.string.home_widget_chats_hint,
        items = snapshot.filters.map { HomeWidgetOption(it.id, it.title) },
        default = HOME_WIDGET_FILTER_ALL,
    )

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ): Chats {
        val filter = snapshot.filter(settings.choice.firstOrNull())
        val rows = snapshot.chatsIn(filter).take(MAX_ROWS)
        return Chats(filter, rows.map { HomeWidgetRowItem(it, images) })
    }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: Chats) {
        if (snapshot.privacy == HomeWidgetPrivacy.COUNTS) {
            HomeWidgetCountOnly(snapshot)
            return
        }
        val compact = LocalSize.current.width < WIDE.width
        val time = HomeWidgetTime(snapshot)
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(
                title = if (data.filter.id == HOME_WIDGET_FILTER_ALL) {
                    snapshot.strings["chats"].orEmpty()
                } else {
                    data.filter.title
                },
                count = snapshot.unreadIn(data.filter),
                url = snapshot.spaces.firstOrNull { data.filter.id == "space:${it.id}" }?.url,
            )
            if (data.rows.isEmpty()) {
                val isUnread = data.filter.id == HOME_WIDGET_FILTER_UNREAD
                HomeWidgetMessage(
                    snapshot.strings[if (isUnread) "allRead" else "noChats"].orEmpty(),
                )
            } else {
                LazyColumn(GlanceModifier.fillMaxWidth().defaultWeight()) {
                    // Mit fester ID bleibt die Stelle beim Neuzeichnen stehen.
                    items(data.rows, itemId = { it.row.id.hashCode().toLong() }) {
                        HomeWidgetChatRow(it, snapshot, time, compact)
                    }
                }
            }
        }
    }

    private companion object {
        val NARROW = DpSize(110.dp, 110.dp)
        val WIDE = DpSize(220.dp, 110.dp)

        /** Je Größe geht die ganze Liste an den Launcher, und das hat Grenzen. */
        const val MAX_ROWS = 25
    }
}
