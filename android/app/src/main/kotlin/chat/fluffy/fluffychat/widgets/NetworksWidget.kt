package chat.fluffy.fluffychat.widgets

import android.graphics.Bitmap
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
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
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class NetworksWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = NetworksWidget()
}

/** Ob die Netze verbunden sind. Ihre Namen sind auch bei `counts` erlaubt. */
class NetworksWidget : HomeWidget<List<NetworksWidget.Entry>>() {
    data class Entry(val network: HomeWidgetNetwork, val logo: Bitmap?)

    override val sizeMode = SizeMode.Responsive(setOf(SMALL, TALL, WIDE, LARGE))

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = snapshot.networks.sortedBy { it.shownState }
        .map { Entry(it, images.network(it.id, LOGO)) }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: List<Entry>) {
        val size = LocalSize.current
        val isWide = size.width >= WIDE.width
        val time = HomeWidgetTime(snapshot)
        val allConnected =
            snapshot.strings["allConnected"].takeIf { snapshot.networks.allConnected() }
        if (size == SMALL && allConnected != null) {
            AllConnected(allConnected, snapshot.reminder, time)
            return
        }
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(
                snapshot.strings["networks"].orEmpty(),
                url = HomeWidgetLink.NETWORKS,
                note = allConnected.takeIf { isWide },
            )
            if (!isWide && allConnected != null) HomeWidgetSection(allConnected)
            snapshot.reminder?.let { Reminder(it, snapshot, time) }
            if (data.isEmpty()) {
                HomeWidgetMessage(
                    snapshot.strings["homeNothing"].orEmpty(), HomeWidgetLink.NETWORKS,
                )
            } else {
                LazyVerticalGrid(
                    gridCells = GridCells.Fixed(if (isWide) 2 else 1),
                    modifier = GlanceModifier.fillMaxWidth().defaultWeight()
                        .padding(horizontal = 8.dp),
                ) { items(data) { Network(it, snapshot, time) } }
            }
        }
    }

    /** Passen die Logos nicht hin, reicht die Entwarnung. */
    @Composable
    private fun AllConnected(text: String, reminder: HomeWidgetReminder?, time: HomeWidgetTime) {
        val colors = LocalHomeWidgetColors.current
        Column(
            GlanceModifier.fillMaxSize().padding(12.dp).opens(HomeWidgetLink.NETWORKS),
            verticalAlignment = Alignment.CenterVertically,
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            HomeWidgetIcon(R.drawable.home_widget_check, colors.success, 36.dp)
            Text(
                text,
                style = TextStyle(
                    colors.onSurface, 14.sp, FontWeight.Medium, textAlign = TextAlign.Center,
                ),
                maxLines = 2,
            )
            if (reminder != null) {
                Text(
                    "${reminder.title} · ${time.clock(reminder.time)}",
                    style = TextStyle(
                        color = colors.onSurfaceVariant,
                        fontSize = 11.sp,
                        textAlign = TextAlign.Center,
                    ),
                    maxLines = 2,
                )
            }
        }
    }

    @Composable
    private fun Network(entry: Entry, snapshot: HomeWidgetSnapshot, time: HomeWidgetTime) {
        val colors = LocalHomeWidgetColors.current
        val (network, logo) = entry
        val state = network.shownState
        val stateText = snapshot.strings[state.text].orEmpty()
        val ago = network.checkedAt?.let { time.since(it) }
        val description = snapshot.describe(network.title, stateText, ago)
        val isDown = state == HomeWidgetNetworkState.DISCONNECTED
        val (icon, iconColor) = when (state) {
            HomeWidgetNetworkState.DISCONNECTED -> R.drawable.home_widget_warning to colors.onError
            HomeWidgetNetworkState.UNKNOWN ->
                R.drawable.home_widget_unknown to colors.onSurfaceVariant
            HomeWidgetNetworkState.CONNECTED -> R.drawable.home_widget_check to colors.success
        }
        Box(GlanceModifier.fillMaxWidth().padding(3.dp)) {
            Row(
                GlanceModifier.fillMaxWidth()
                    .card(if (isDown) colors.error else colors.surface)
                    .padding(horizontal = 8.dp, vertical = 6.dp)
                    .opens(HomeWidgetLink.NETWORKS)
                    .semantics { contentDescription = description },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HomeWidgetAvatarImage(
                    // Ohne Logo steht der erste Buchstabe da.
                    HomeWidgetAvatar(null, network.title.take(1), null, null), logo, size = LOGO,
                )
                Spacer(GlanceModifier.width(8.dp))
                Column(GlanceModifier.defaultWeight()) {
                    Text(
                        network.title,
                        style = TextStyle(
                            if (isDown) colors.onError else colors.onSurface,
                            13.sp,
                            if (isDown) FontWeight.Bold else FontWeight.Medium,
                        ),
                        maxLines = 1,
                    )
                    Text(
                        // Steht das Symbol für „verbunden“, zählt nur noch, seit wann.
                        if (state == HomeWidgetNetworkState.CONNECTED) ago.orEmpty() else stateText,
                        style = TextStyle(
                            if (isDown) colors.onError else colors.onSurfaceVariant, 11.sp,
                        ),
                        maxLines = 1,
                    )
                }
                HomeWidgetIcon(icon, iconColor)
            }
        }
    }

    /** Steht bisher nur auf dem iPhone im Snapshot. */
    @Composable
    private fun Reminder(
        reminder: HomeWidgetReminder,
        snapshot: HomeWidgetSnapshot,
        time: HomeWidgetTime,
    ) {
        val colors = LocalHomeWidgetColors.current
        val due = time.clock(reminder.time)
        val description = snapshot.describe(reminder.title, due)
        Row(
            GlanceModifier.fillMaxWidth()
                .padding(start = 16.dp, end = 12.dp, bottom = 6.dp)
                .opens(HomeWidgetLink.NETWORKS)
                .semantics { contentDescription = description },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HomeWidgetIcon(R.drawable.home_widget_bell, colors.primary, 14.dp)
            Text(
                "${reminder.title} · $due",
                modifier = GlanceModifier.defaultWeight().padding(start = 6.dp),
                style = TextStyle(colors.onSurfaceVariant, 12.sp),
                maxLines = 1,
            )
        }
    }

    private companion object {
        val SMALL = DpSize(110.dp, 110.dp)
        val TALL = DpSize(110.dp, 200.dp)
        val WIDE = DpSize(250.dp, 110.dp)

        /** Ohne sie gälte ein großes, fast quadratisches Widget als [TALL]. */
        val LARGE = DpSize(WIDE.width, TALL.height)

        val LOGO = 28.dp
    }
}
