package chat.fluffy.fluffychat.widgets

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.coerceIn
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class PeopleWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = PeopleWidget()
}

/** Bis zu acht Gesichter zum Antippen. */
class PeopleWidget : HomeWidget<List<HomeWidgetRowItem>>() {
    override val sizeMode = SizeMode.Responsive(
        WIDTHS.flatMap { width -> HEIGHTS.map { DpSize(width, it) } }.toSet(),
    )

    override fun options(context: Context, snapshot: HomeWidgetSnapshot) = HomeWidgetOptions(
        title = R.string.home_widget_people_name,
        hint = R.string.home_widget_people_hint,
        items = snapshot.people.map { HomeWidgetOption(it.id, it.title) },
        max = MAX_PEOPLE,
    )

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = snapshot.people.chosen(settings.choice) { it.id }.take(MAX_PEOPLE).map {
        // Ein Bild für alle Größen, sonst ginge jede einzeln an den Launcher.
        HomeWidgetRowItem(
            it,
            images.avatar(it.avatar, MAX_AVATAR),
            images.network(it.network, HOME_WIDGET_LOGO),
        )
    }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: List<HomeWidgetRowItem>) {
        if (data.isEmpty()) {
            val texts = snapshot.localized(LocalContext.current)
            HomeWidgetMessage(
                snapshot.emptyText(texts.getString(R.string.home_widget_people_empty)),
            )
            return
        }
        val size = LocalSize.current
        val columns = ((size.width + 10.dp) / 60.dp).toInt().coerceAtMost(data.size)
        val rows = (size.height / 75.dp).toInt()
        val shown = data.take(columns * rows)
        val lines = (shown.size + columns - 1) / columns
        val avatar = minOf(
            (size.width - GRID_PADDING) / columns - 8.dp,
            (size.height - GRID_PADDING) / lines - NAME_HEIGHT,
        ).coerceIn(36.dp, MAX_AVATAR)
        HomeWidgetGrid(shown, columns) { Person(it, snapshot, avatar) }
    }

    @Composable
    private fun Person(item: HomeWidgetRowItem, snapshot: HomeWidgetSnapshot, size: Dp) {
        val row = item.row
        val description =
            snapshot.describe(row.title, network = row.network, unread = row.unread)
        Column(
            GlanceModifier.fillMaxWidth()
                .opens(row.url)
                .semantics { contentDescription = description },
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(GlanceModifier.size(size), contentAlignment = Alignment.TopEnd) {
                HomeWidgetAvatarImage(row.avatar, item.avatar, item.logo, size)
                HomeWidgetUnreadBadge(row.unread, row.mention, row.muted)
            }
            Text(
                text = row.title,
                modifier = GlanceModifier.fillMaxWidth().padding(top = 2.dp),
                style = TextStyle(
                    LocalHomeWidgetColors.current.onSurface,
                    11.sp,
                    if (row.unread > 0) FontWeight.Bold else FontWeight.Normal,
                    textAlign = TextAlign.Center,
                ),
                maxLines = 1,
            )
        }
    }

    private companion object {
        const val MAX_PEOPLE = 8
        val MAX_AVATAR = 72.dp

        val GRID_PADDING = 16.dp
        val NAME_HEIGHT = 20.dp

        /** Zwei, drei und vier Spalten, eine, zwei und drei Zeilen. */
        val WIDTHS = listOf(110.dp, 180.dp, 250.dp)
        val HEIGHTS = listOf(110.dp, 160.dp, 240.dp)
    }
}
