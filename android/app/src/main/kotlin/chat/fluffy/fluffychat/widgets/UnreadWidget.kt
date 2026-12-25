package chat.fluffy.fluffychat.widgets

import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.ColorFilter
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalContext
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class UnreadWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = UnreadWidget()
}

/** Wie viele Chats ungelesen sind; mit mehr Platz auch, welche. */
class UnreadWidget : HomeWidget<List<HomeWidgetRow>>() {
    override val sizeMode = SizeMode.Responsive(setOf(TINY, FLAT, SMALL, WIDE, TALL))

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ): List<HomeWidgetRow> {
        // Stumme Chats mit neuer Nachricht zählen nicht mit, neben dem Haken
        // stünde sonst ihr Name.
        if (snapshot.unreadChats == 0) return emptyList()
        return snapshot.chats.filter { it.unread > 0 }.take(MAX_NAMES)
    }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: List<HomeWidgetRow>) {
        val size = LocalSize.current
        val hidden = snapshot.privacy == HomeWidgetPrivacy.COUNTS
        if (hidden && snapshot.unreadChats > 0 && size.height >= SMALL.height) {
            HomeWidgetCountOnly(snapshot)
            return
        }
        val texts = snapshot.localized(LocalContext.current)
        // Anderswo Gelesenes senkt zuerst nur die Zahl der Chats.
        val mentioned = minOf(snapshot.unreadMentions, snapshot.unreadChats)
        val mentions = mentioned.takeIf { it > 0 }?.let {
            texts.resources.getQuantityString(R.plurals.home_widget_mentions, it, it)
        }
        val label = snapshot.strings[if (snapshot.unreadChats > 0) "unread" else "allRead"]
            .orEmpty()
        val description = when (val count = snapshot.unreadChats) {
            0 -> label
            else -> snapshot.describe("$label: $count", mentions)
        }
        Box(
            GlanceModifier.fillMaxSize()
                .opens(snapshot.onlyUnread()?.url)
                .semantics { contentDescription = description },
            contentAlignment = Alignment.Center,
        ) {
            when {
                size == TINY -> Tiny(snapshot, mentioned > 0)
                size == FLAT -> Row(verticalAlignment = Alignment.CenterVertically) {
                    Count(snapshot, 28.sp, 28.dp)
                    Spacer(GlanceModifier.width(8.dp))
                    Label(label, mentions)
                }
                data.isEmpty() -> CountAndLabel(snapshot, label, mentions)
                size == WIDE -> Row(
                    GlanceModifier.fillMaxSize().padding(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CountAndLabel(snapshot, label, mentions)
                    Spacer(GlanceModifier.width(16.dp))
                    Names(data.take(4), GlanceModifier.defaultWeight())
                }
                size == TALL -> Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    CountAndLabel(snapshot, label, mentions)
                    Names(data, GlanceModifier.padding(top = 8.dp, start = 12.dp, end = 12.dp))
                }
                else -> CountAndLabel(snapshot, label, mentions)
            }
        }
    }

    /**
     * Für einen Platz auf dem Homescreen: nur die Zahl, bei Erwähnungen mit „@“
     * darunter. Daneben oder darüber gelegt ist kein Platz.
     */
    @Composable
    private fun Tiny(snapshot: HomeWidgetSnapshot, isMentioned: Boolean) {
        val colors = LocalHomeWidgetColors.current
        val size = when {
            homeWidgetCount(snapshot.unreadChats).length > 2 -> 18.sp
            isMentioned -> 20.sp
            else -> 24.sp
        }
        Column(
            GlanceModifier.padding(horizontal = 4.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Count(snapshot, size, 24.dp)
            if (isMentioned) HomeWidgetBadge("@", colors.primary, colors.onPrimary)
        }
    }

    @Composable
    private fun CountAndLabel(snapshot: HomeWidgetSnapshot, label: String, mentions: String?) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Count(snapshot, 40.sp, 44.dp)
            Label(label, mentions)
        }
    }

    /** Die Zahl, ohne Ungelesene ein Haken. */
    @Composable
    private fun Count(snapshot: HomeWidgetSnapshot, size: TextUnit, icon: Dp) {
        val colors = LocalHomeWidgetColors.current
        if (snapshot.unreadChats > 0) {
            Text(
                homeWidgetCount(snapshot.unreadChats),
                style = TextStyle(colors.primary, size, FontWeight.Bold),
                maxLines = 1,
            )
        } else {
            Image(
                ImageProvider(R.drawable.home_widget_check),
                contentDescription = null,
                modifier = GlanceModifier.size(icon),
                colorFilter = ColorFilter.tint(colors.success),
            )
        }
    }

    @Composable
    private fun Label(label: String, mentions: String?) {
        val colors = LocalHomeWidgetColors.current
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(label, style = TextStyle(colors.onSurface, 14.sp, FontWeight.Medium), maxLines = 1)
            if (mentions != null) {
                Text(
                    mentions,
                    style = TextStyle(colors.primary, 12.sp, FontWeight.Medium),
                    maxLines = 1,
                )
            }
        }
    }

    @Composable
    private fun Names(rows: List<HomeWidgetRow>, modifier: GlanceModifier) {
        val colors = LocalHomeWidgetColors.current
        Column(modifier) {
            for (row in rows) {
                Text(row.title, style = TextStyle(colors.onSurface, 13.sp), maxLines = 1)
            }
        }
    }

    private companion object {
        val TINY = DpSize(40.dp, 40.dp)
        val FLAT = DpSize(110.dp, 40.dp)
        val SMALL = DpSize(110.dp, 110.dp)
        val WIDE = DpSize(220.dp, 110.dp)
        val TALL = DpSize(110.dp, 200.dp)

        /** So viele passen in [TALL] unter die Zahl. */
        const val MAX_NAMES = 5
    }
}
