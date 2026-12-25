package chat.fluffy.fluffychat.widgets

import android.content.Context
import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.lazy.GridCells
import androidx.glance.appwidget.lazy.LazyVerticalGrid
import androidx.glance.appwidget.lazy.items
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class SpacesWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = SpacesWidget()
}

/** Kacheln, die die Chatliste im Space öffnen. */
class SpacesWidget : HomeWidget<List<SpacesWidget.Tile>>() {
    data class Tile(val space: HomeWidgetSpace, val image: Bitmap?)

    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE))

    override fun options(context: Context, snapshot: HomeWidgetSnapshot) = HomeWidgetOptions(
        title = R.string.home_widget_spaces_name,
        hint = R.string.home_widget_spaces_hint,
        items = snapshot.spaces.map { HomeWidgetOption(it.id, it.title) },
        max = Int.MAX_VALUE,
    )

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = snapshot.spaces.chosen(settings.choice) { it.id }
        .map { Tile(it, images.avatar(it.avatar, AVATAR)) }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: List<Tile>) {
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(snapshot.strings["spaces"].orEmpty())
            if (data.isEmpty()) {
                val texts = snapshot.localized(LocalContext.current)
                HomeWidgetMessage(
                    snapshot.emptyText(texts.getString(R.string.home_widget_spaces_empty)),
                )
            } else {
                LazyVerticalGrid(
                    gridCells = GridCells.Fixed(if (LocalSize.current.width < WIDE.width) 1 else 2),
                    modifier = GlanceModifier.fillMaxWidth().defaultWeight()
                        .padding(horizontal = 8.dp),
                ) {
                    items(data, itemId = { it.space.id.hashCode().toLong() }) {
                        SpaceTile(it, snapshot)
                    }
                }
            }
        }
    }

    @Composable
    private fun SpaceTile(tile: Tile, snapshot: HomeWidgetSnapshot) {
        val colors = LocalHomeWidgetColors.current
        val space = tile.space
        val description = snapshot.describe(space.title, unread = space.unread)
        Box(GlanceModifier.fillMaxWidth().padding(4.dp)) {
            Row(
                GlanceModifier.fillMaxWidth()
                    .card(colors.surface)
                    .padding(8.dp)
                    .opens(space.url)
                    .semantics { contentDescription = description },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HomeWidgetAvatarImage(space.avatar, tile.image, size = AVATAR)
                Spacer(GlanceModifier.width(8.dp))
                Text(
                    text = space.title,
                    modifier = GlanceModifier.defaultWeight(),
                    style = TextStyle(
                        colors.onSurface,
                        14.sp,
                        if (space.unread > 0) FontWeight.Bold else FontWeight.Normal,
                    ),
                    maxLines = 1,
                )
                if (space.unread > 0) {
                    Spacer(GlanceModifier.width(4.dp))
                    HomeWidgetUnreadBadge(space.unread)
                }
            }
        }
    }

    private companion object {
        val NARROW = DpSize(110.dp, 110.dp)
        val WIDE = DpSize(250.dp, 110.dp)
        val AVATAR = 32.dp
    }
}
