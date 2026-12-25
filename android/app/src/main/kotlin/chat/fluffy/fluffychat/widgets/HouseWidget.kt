package chat.fluffy.fluffychat.widgets

import androidx.annotation.DrawableRes
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceModifier
import androidx.glance.LocalSize
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class HouseWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = HouseWidget()
}

/** „Zuhause“: Strom, Lichter, Offenes, Heizung und die letzte Meldung. */
class HouseWidget : HomeWidget<HouseWidget.House>() {
    data class House(
        val tiles: List<Tile>,
        val climate: List<HomeWidgetClimate>,
        val exposed: List<String>,
        val notice: HomeWidgetNotice?,
    ) {
        val isEmpty get() = tiles.isEmpty() && climate.isEmpty() && exposed.isEmpty() && notice == null
    }

    /** [label] ist der Schlüssel in den Texten, [percent] der Balken darunter. */
    data class Tile(
        @param:DrawableRes val icon: Int,
        val label: String,
        val value: String,
        val names: List<String> = emptyList(),
        val percent: Double? = null,
    )

    override val sizeMode = SizeMode.Responsive(setOf(SMALL, TALL, WIDE, LARGE))

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ): House {
        val numbers = HomeWidgetNumbers(snapshot.locale)
        val status = snapshot.home?.knownStatus
        return House(
            tiles = if (status == null) {
                emptyList()
            } else {
                listOfNotNull(
                    status.pvWatts?.let {
                        Tile(R.drawable.home_widget_sun, "homePv", numbers.watts(it))
                    },
                    status.batteryPercent?.let {
                        Tile(
                            R.drawable.home_widget_battery, "homeBattery", numbers.percent(it),
                            percent = it,
                        )
                    },
                    Tile(
                        R.drawable.home_widget_light, "homeLights",
                        numbers.count(status.lightsOn.size), status.lightsOn,
                    ),
                    Tile(
                        R.drawable.home_widget_cover, "homeCovers",
                        numbers.count(status.coversOpen.size), status.coversOpen,
                    ),
                )
            },
            climate = status?.climate.orEmpty()
                .filter { it.current != null || it.target != null },
            exposed = status?.exposed.orEmpty(),
            notice = snapshot.home?.notice,
        )
    }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: House) {
        val url = snapshot.home?.url
        val size = LocalSize.current
        if (size == SMALL && data.tiles.isNotEmpty()) {
            Summary(data.tiles, snapshot, url)
            return
        }
        val isWide = size.width >= WIDE.width
        val time = HomeWidgetTime(snapshot)
        // Nicht `status.updatedAt`: Das ist die letzte Änderung, und ein ruhiges
        // Haus ist nicht veraltet. Die Meldung hat ihre eigene Zeit.
        val updated = snapshot.updatedText(snapshot.generatedAt, time)
            .takeIf { data.tiles.isNotEmpty() }
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(
                snapshot.strings["home"].orEmpty(),
                url = url,
                note = updated.takeIf { isWide },
            )
            if (data.isEmpty) {
                HomeWidgetMessage(snapshot.emptyText(snapshot.strings["homeNothing"]), url)
            } else {
                val columns = if (isWide) 2 else 1
                LazyColumn(
                    GlanceModifier.fillMaxWidth().defaultWeight().padding(horizontal = 8.dp),
                ) {
                    items(data.tiles.chunked(columns)) { line ->
                        Row(GlanceModifier.fillMaxWidth()) {
                            for (tile in line) {
                                Box(GlanceModifier.defaultWeight().padding(3.dp)) {
                                    TileCard(tile, snapshot, url)
                                }
                            }
                            repeat(columns - line.size) { Spacer(GlanceModifier.defaultWeight()) }
                        }
                    }
                    if (data.climate.isNotEmpty()) {
                        item { HomeWidgetSection(snapshot.strings["homeClimate"].orEmpty()) }
                        items(data.climate) { Climate(it, snapshot, url) }
                    }
                    if (data.exposed.isNotEmpty()) {
                        item {
                            Line(
                                R.drawable.home_widget_globe,
                                data.exposed.joinToString(", "),
                                snapshot.strings["homeExposed"],
                                snapshot,
                                url,
                            )
                        }
                    }
                    data.notice?.let { notice ->
                        item {
                            Line(
                                R.drawable.home_widget_bell,
                                notice.text ?: snapshot.strings["noPreview"].orEmpty(),
                                time.since(notice.time),
                                snapshot,
                                notice.url ?: url,
                            )
                        }
                    }
                    if (!isWide && updated != null) item { HomeWidgetSection(updated) }
                }
            }
        }
    }

    /** Für zwei mal zwei Plätze: nur Symbole und Zahlen, alles auf einen Blick. */
    @Composable
    private fun Summary(tiles: List<Tile>, snapshot: HomeWidgetSnapshot, url: String?) {
        val colors = LocalHomeWidgetColors.current
        val description = tiles.joinToString(", ") { "${snapshot.strings[it.label].orEmpty()}: ${it.value}" }
        Column(
            GlanceModifier.fillMaxSize()
                .padding(horizontal = 16.dp, vertical = 8.dp)
                .opens(url)
                .semantics { contentDescription = description },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            for (tile in tiles) {
                Row(
                    GlanceModifier.padding(vertical = 1.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HomeWidgetIcon(tile.icon, colors.primary)
                    Text(
                        tile.value,
                        modifier = GlanceModifier.padding(start = 8.dp),
                        style = TextStyle(colors.onSurface, 15.sp, FontWeight.Bold),
                        maxLines = 1,
                    )
                }
            }
        }
    }

    @Composable
    private fun TileCard(tile: Tile, snapshot: HomeWidgetSnapshot, url: String?) {
        val colors = LocalHomeWidgetColors.current
        val label = snapshot.strings[tile.label].orEmpty()
        val names = tile.names.joinToString(", ")
        val description = snapshot.describe("$label: ${tile.value}", names.ifEmpty { null })
        Column(
            GlanceModifier.fillMaxWidth()
                .card(colors.surface)
                .padding(horizontal = 10.dp, vertical = 8.dp)
                .opens(url)
                .semantics { contentDescription = description },
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                HomeWidgetIcon(tile.icon, colors.primary, 14.dp)
                Text(
                    label,
                    modifier = GlanceModifier.padding(start = 4.dp),
                    style = TextStyle(colors.onSurfaceVariant, 12.sp),
                    maxLines = 1,
                )
            }
            Text(
                tile.value,
                style = TextStyle(colors.onSurface, 18.sp, FontWeight.Bold),
                maxLines = 1,
            )
            // Immer gleich hoch, damit Kacheln nebeneinander auf einer Linie enden.
            Box(GlanceModifier.height(16.dp), contentAlignment = Alignment.CenterStart) {
                if (tile.percent != null) {
                    Bar(tile.percent)
                } else {
                    Text(names, style = TextStyle(colors.onSurfaceVariant, 11.sp), maxLines = 1)
                }
            }
        }
    }

    /** Selbst gezeichnet: LinearProgressIndicator nimmt Farben erst ab Android 12 an. */
    @Composable
    private fun Bar(percent: Double) {
        val colors = LocalHomeWidgetColors.current
        val height = 6.dp
        Box(
            GlanceModifier.width(BAR).height(height).pill(colors.outlineVariant),
            contentAlignment = Alignment.CenterStart,
        ) {
            if (percent > 0) {
                // Schmaler als hoch wäre die Füllung keine runde Form mehr.
                val filled = maxOf(BAR * (percent.coerceAtMost(100.0) / 100).toFloat(), height)
                Spacer(GlanceModifier.width(filled).height(height).pill(colors.primary))
            }
        }
    }

    /** Ist und Soll, „21,5° / 22°“. */
    @Composable
    private fun Climate(climate: HomeWidgetClimate, snapshot: HomeWidgetSnapshot, url: String?) {
        val colors = LocalHomeWidgetColors.current
        val numbers = HomeWidgetNumbers(snapshot.locale)
        val current = climate.current?.let(numbers::degrees) ?: "–"
        val target = climate.target?.let { " / ${numbers.degrees(it)}" }.orEmpty()
        val description = snapshot.describe(climate.name, current + target)
        Row(
            GlanceModifier.fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 3.dp)
                .opens(url)
                .semantics { contentDescription = description },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HomeWidgetIcon(R.drawable.home_widget_heating, colors.onSurfaceVariant)
            Text(
                climate.name,
                modifier = GlanceModifier.defaultWeight().padding(horizontal = 6.dp),
                style = TextStyle(colors.onSurface, 13.sp),
                maxLines = 1,
            )
            Text(
                current,
                style = TextStyle(colors.onSurface, 13.sp, FontWeight.Bold),
                maxLines = 1,
            )
            Text(target, style = TextStyle(colors.onSurfaceVariant, 13.sp), maxLines = 1)
        }
    }

    @Composable
    private fun Line(
        @DrawableRes icon: Int,
        text: String,
        detail: String?,
        snapshot: HomeWidgetSnapshot,
        url: String?,
    ) {
        val colors = LocalHomeWidgetColors.current
        val description = snapshot.describe(text, detail)
        Row(
            GlanceModifier.fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 6.dp)
                .opens(url)
                .semantics { contentDescription = description },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            HomeWidgetIcon(icon, colors.onSurfaceVariant)
            Column(GlanceModifier.defaultWeight().padding(start = 8.dp)) {
                Text(text, style = TextStyle(colors.onSurface, 13.sp), maxLines = 2)
                if (detail != null) {
                    Text(
                        detail,
                        style = TextStyle(colors.onSurfaceVariant, 11.sp),
                        maxLines = 1,
                    )
                }
            }
        }
    }

    private companion object {
        val SMALL = DpSize(110.dp, 110.dp)
        val TALL = DpSize(110.dp, 200.dp)
        val WIDE = DpSize(220.dp, 110.dp)

        /** Ohne sie gälte ein großes, fast quadratisches Widget als [TALL]. */
        val LARGE = DpSize(WIDE.width, TALL.height)

        /** Passt auch in die schmalste Kachel. */
        val BAR = 60.dp
    }
}
