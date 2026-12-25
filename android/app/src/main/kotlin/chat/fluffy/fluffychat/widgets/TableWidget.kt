package chat.fluffy.fluffychat.widgets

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
import androidx.glance.appwidget.lazy.LazyColumn
import androidx.glance.appwidget.lazy.items
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.padding
import androidx.glance.semantics.contentDescription
import androidx.glance.semantics.semantics
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import chat.fluffy.fluffychat.R

class TableWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = TableWidget()
}

/** Der Spieltisch: wer dran ist und wie es den Helden geht. */
class TableWidget : HomeWidget<TableWidget.Heroes>() {
    data class Heroes(val party: List<HomeWidgetHero>, val foes: List<HomeWidgetHero>)

    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE, WIDER))

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ): Heroes {
        val (foes, party) = snapshot.table?.heroes.orEmpty().partition { it.foe }
        return Heroes(party, foes)
    }

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: Heroes) {
        val table = snapshot.table
        if (table == null) {
            Column(GlanceModifier.fillMaxSize()) {
                HomeWidgetHeader(snapshot.strings["table"].orEmpty())
                HomeWidgetMessage(snapshot.emptyText(snapshot.strings["noTable"]))
            }
            return
        }
        val isWide = LocalSize.current.width >= WIDE.width
        val status = snapshot.statusOf(table)
        // Die letzte Nachricht am Tisch: Der Abend kann längst vorbei sein.
        val updated = snapshot.updatedText(table.updatedAt, HomeWidgetTime(snapshot))
        Column(GlanceModifier.fillMaxSize()) {
            HomeWidgetHeader(
                table.title.ifBlank { snapshot.strings["table"].orEmpty() },
                url = table.url,
                note = updated.takeIf { isWide },
            )
            if (status == null && table.heroes.isEmpty()) {
                HomeWidgetMessage(updated.takeUnless { isWide }.orEmpty(), table.url)
            } else {
                LazyColumn(GlanceModifier.fillMaxWidth().defaultWeight()) {
                    if (status != null) item { Status(status, table.url) }
                    items(data.party) { Hero(it, snapshot, table.url) }
                    if (data.foes.isNotEmpty()) {
                        item {
                            val texts = snapshot.localized(LocalContext.current)
                            HomeWidgetSection(texts.getString(R.string.home_widget_table_foes))
                        }
                        items(data.foes) { Hero(it, snapshot, table.url) }
                    }
                    if (!isWide && updated != null) item { HomeWidgetSection(updated) }
                }
            }
        }
    }

    /** Wer dran ist, fällt auf; was die Spielleitung tut, steht nur da. */
    @Composable
    private fun Status(status: HomeWidgetTableStatus, url: String?) {
        val colors = LocalHomeWidgetColors.current
        val row = GlanceModifier.fillMaxWidth()
        Box(row.padding(horizontal = 8.dp, vertical = 2.dp)) {
            Column(
                (if (status.isTurn) row.card(colors.primaryContainer) else row)
                    .padding(horizontal = 8.dp, vertical = 6.dp)
                    .opens(url),
            ) {
                Text(
                    status.text,
                    style = TextStyle(
                        if (status.isTurn) colors.onPrimaryContainer else colors.onSurfaceVariant,
                        14.sp,
                        if (status.isTurn) FontWeight.Bold else FontWeight.Normal,
                    ),
                    maxLines = 2,
                )
                if (status.ask != null) {
                    Text(
                        status.ask,
                        style = TextStyle(colors.onPrimaryContainer, 13.sp),
                        maxLines = 2,
                    )
                }
            }
        }
    }

    @Composable
    private fun Hero(hero: HomeWidgetHero, snapshot: HomeWidgetSnapshot, url: String?) {
        val colors = LocalHomeWidgetColors.current
        val width = LocalSize.current.width
        val conditions = hero.conditions.joinToString(", ")
        val description = snapshot.describe(
            hero.name,
            *hero.values.map { "${it.label} ${it.value}".trim() }.toTypedArray(),
            conditions.ifEmpty { null },
        )
        val row = GlanceModifier.fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .opens(url)
            .semantics { contentDescription = description }
        if (width >= WIDE.width) {
            Row(row, verticalAlignment = Alignment.CenterVertically) {
                Column(GlanceModifier.defaultWeight().padding(end = 6.dp)) {
                    Name(hero, conditions)
                }
                Values(hero.shownValues(if (width >= WIDER.width) 3 else 2))
            }
        } else {
            Column(row) {
                Name(hero, conditions)
                Values(hero.shownValues(1))
            }
        }
    }

    @Composable
    private fun Name(hero: HomeWidgetHero, conditions: String) {
        val colors = LocalHomeWidgetColors.current
        Text(
            hero.name,
            style = TextStyle(
                if (hero.foe) colors.onSurfaceVariant else colors.onSurface,
                14.sp,
                FontWeight.Medium,
            ),
            maxLines = 1,
        )
        if (conditions.isNotEmpty()) {
            Text(conditions, style = TextStyle(colors.warning, 12.sp), maxLines = 1)
        }
    }

    /** Niedriges Leben als gefüllte Marke, damit es nicht nur an der Farbe hängt. */
    @Composable
    private fun Values(values: List<HomeWidgetHeroValue>) {
        val colors = LocalHomeWidgetColors.current
        Row(verticalAlignment = Alignment.CenterVertically) {
            values.forEachIndexed { index, value ->
                val gap = if (index == 0) 0.dp else 6.dp
                val text = "${value.label} ${value.value}".trim()
                if (value.low) {
                    Box(GlanceModifier.padding(start = gap)) {
                        Text(
                            text,
                            modifier = GlanceModifier.pill(colors.error)
                                .padding(horizontal = 8.dp, vertical = 2.dp),
                            style = TextStyle(colors.onError, 13.sp, FontWeight.Bold),
                            maxLines = 1,
                        )
                    }
                } else {
                    Text(
                        text,
                        modifier = GlanceModifier.padding(start = gap),
                        style = TextStyle(colors.onSurface, 13.sp),
                        maxLines = 1,
                    )
                }
            }
        }
    }

    private companion object {
        val NARROW = DpSize(110.dp, 110.dp)
        val WIDE = DpSize(220.dp, 110.dp)
        val WIDER = DpSize(320.dp, 110.dp)
    }
}
