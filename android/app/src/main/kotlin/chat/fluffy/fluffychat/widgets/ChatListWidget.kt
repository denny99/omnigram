package chat.fluffy.fluffychat.widgets

import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.layout.Column
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth

class ChatListWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = ChatListWidget()
}

/** Die neuesten Chats zum Scrollen. */
class ChatListWidget : HomeWidget<List<HomeWidgetRowItem>>() {
    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE))

    override fun load(snapshot: HomeWidgetSnapshot, images: HomeWidgetImages) =
        snapshot.chats.take(MAX_ROWS).map { HomeWidgetRowItem(it, images) }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: List<HomeWidgetRowItem>) {
        if (snapshot.privacy == HomeWidgetPrivacy.COUNTS) {
            HomeWidgetCountOnly(snapshot)
            return
        }
        val compact = LocalSize.current.width < WIDE.width
        val time = HomeWidgetTime(snapshot)
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(snapshot.strings["chats"].orEmpty(), snapshot.unreadChats)
            if (data.isEmpty()) {
                HomeWidgetMessage(snapshot.strings["noChats"].orEmpty())
            } else {
                LazyColumn(GlanceModifier.fillMaxWidth().defaultWeight()) {
                    // Mit fester ID bleibt die Stelle beim Neuzeichnen stehen.
                    items(data, itemId = { it.row.id.hashCode().toLong() }) {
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
