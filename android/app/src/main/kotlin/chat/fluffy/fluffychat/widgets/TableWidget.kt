package chat.fluffy.fluffychat.widgets

import android.content.Context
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
import androidx.glance.appwidget.lazy.itemsIndexed
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ColumnScope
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

class TableWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget = TableWidget()
}

/**
 * Die Spielrunden: eine im Detail oder alle als Liste. Welche Ansicht gilt,
 * sagt [tableView].
 */
class TableWidget : HomeWidget<HomeWidgetTableView>() {
    override val sizeMode = SizeMode.Responsive(setOf(NARROW, WIDE, WIDER))

    override fun options(context: Context, snapshot: HomeWidgetSnapshot): HomeWidgetOptions {
        val tables = snapshot.tables.map { HomeWidgetOption(it.id, snapshot.titleOf(it)) }
        val all = HomeWidgetOption(
            HOME_WIDGET_TABLES_ALL, context.getString(R.string.home_widget_table_all),
        )
        return HomeWidgetOptions(
            title = R.string.home_widget_table_name,
            hint = R.string.home_widget_table_hint,
            // Leer bleibt leer: Dann steht in den Einstellungen, warum.
            items = if (tables.isEmpty()) tables else listOf(all) + tables,
            default = HOME_WIDGET_TABLES_ALL,
        )
    }

    override fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ) = snapshot.tableView(settings.choice.firstOrNull())

    @Composable
    override fun Content(snapshot: HomeWidgetSnapshot, data: HomeWidgetTableView) {
        Column(GlanceModifier.fillMaxSize()) {
            when (data) {
                is HomeWidgetTableView.Message -> {
                    HomeWidgetHeader(snapshot.strings["table"].orEmpty())
                    HomeWidgetMessage(snapshot.strings[data.text].orEmpty())
                }
                is HomeWidgetTableView.Detail -> Detail(snapshot, data.table)
                is HomeWidgetTableView.Overview -> {
                    HomeWidgetHeader(snapshot.strings["tables"].orEmpty())
                    val time = HomeWidgetTime(snapshot)
                    LazyColumn(GlanceModifier.fillMaxWidth().defaultWeight()) {
                        items(data.tables, itemId = { it.id.hashCode().toLong() }) {
                            Round(it, snapshot, time)
                        }
                    }
                }
            }
        }
    }

    /** Eine Runde in der Übersicht. */
    @Composable
    private fun Round(
        table: HomeWidgetTable,
        snapshot: HomeWidgetSnapshot,
        time: HomeWidgetTime,
    ) {
        val colors = LocalHomeWidgetColors.current
        val title = snapshot.titleOf(table)
        val summary = snapshot.summaryOf(table)
        val ago = if (table.updatedAt > 0) time.since(table.updatedAt) else null
        val isUnread = table.unread > 0
        val description = snapshot.describe(title, summary?.text, ago, unread = table.unread)
        Column(
            GlanceModifier.fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 6.dp)
                .opens(table.url)
                .semantics { contentDescription = description },
        ) {
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    title,
                    modifier = GlanceModifier.defaultWeight(),
                    style = TextStyle(
                        colors.onSurface,
                        14.sp,
                        if (isUnread) FontWeight.Bold else FontWeight.Medium,
                    ),
                    maxLines = 1,
                )
                if (ago != null && LocalSize.current.width >= WIDE.width) {
                    Text(
                        ago,
                        modifier = GlanceModifier.padding(start = 6.dp),
                        style = TextStyle(colors.onSurfaceVariant, 11.sp),
                        maxLines = 1,
                    )
                }
            }
            if (summary != null || isUnread) Row(
                GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically,
            ) {
                val isOffer = summary?.isOffer == true
                // Nur Farbe und Schrift: Eine Fläche dahinter bliebe an einer
                // wiederverwendeten Zeile hängen.
                Text(
                    summary?.text.orEmpty(),
                    modifier = GlanceModifier.defaultWeight(),
                    style = TextStyle(
                        if (isOffer) colors.primary else colors.onSurfaceVariant,
                        13.sp,
                        if (isOffer) FontWeight.Bold else FontWeight.Normal,
                    ),
                    maxLines = 2,
                )
                if (isUnread) {
                    Spacer(GlanceModifier.width(6.dp))
                    HomeWidgetUnreadBadge(table.unread)
                }
            }
        }
    }

    @Composable
    private fun ColumnScope.Detail(snapshot: HomeWidgetSnapshot, table: HomeWidgetTable) {
        val isWide = LocalSize.current.width >= WIDE.width
        val isChat = table.kind == HomeWidgetTableKind.CHAT
        // Die letzte Nachricht am Tisch: Der Abend kann längst vorbei sein.
        val updated = snapshot.updatedText(table.updatedAt, HomeWidgetTime(snapshot))
        HomeWidgetHeader(
            snapshot.titleOf(table),
            count = if (isChat) table.unread else 0,
            url = table.url,
            note = updated.takeIf { isWide },
        )
        val status = snapshot.detailStatusOf(table)
        val isEmpty = status == null && table.heroes.isEmpty() &&
            table.scene == null && table.line == null
        if (isEmpty) {
            // Breit steht der Stand schon im Kopf.
            val text = updated.takeUnless { isWide } ?: snapshot.quietTextOf(table)
            HomeWidgetMessage(text, table.url)
            return
        }
        val colors = LocalHomeWidgetColors.current
        val (foes, party) = table.heroes.partition { it.foe }
        LazyColumn(GlanceModifier.fillMaxWidth().defaultWeight()) {
            if (status != null) item { Status(status, table.url) }
            if (table.scene != null) {
                item { Line(table.scene, table.url, TextStyle(colors.onSurfaceVariant, 12.sp)) }
            }
            if (table.line != null) {
                item { Line(table.line, table.url, TextStyle(colors.onSurface, 14.sp)) }
            }
            // Jede Möglichkeit ein eigener Eintrag: Eine Column zeigt höchstens zehn.
            itemsIndexed(table.offer?.options.orEmpty()) { index, option ->
                Line("${index + 1}. $option", table.url, TextStyle(colors.onSurface, 13.sp))
            }
            items(party) { Hero(it, snapshot, table.url) }
            if (foes.isNotEmpty()) {
                item {
                    val texts = snapshot.localized(LocalContext.current)
                    HomeWidgetSection(texts.getString(R.string.home_widget_table_foes))
                }
                items(foes) { Hero(it, snapshot, table.url) }
            }
            if (!isWide && updated != null) item { HomeWidgetSection(updated) }
        }
    }

    /** Wer dran ist oder dass eine Wahl wartet, fällt auf; was die Spielleitung tut, steht nur da. */
    @Composable
    private fun Status(status: HomeWidgetTableStatus, url: String?) {
        val colors = LocalHomeWidgetColors.current
        val description = listOfNotNull(status.text, status.ask).joinToString(", ")
        Box(
            GlanceModifier.fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 2.dp)
                .opens(url)
                .semantics { contentDescription = description },
        ) {
            Column(
                GlanceModifier.fillMaxWidth()
                    // Die Kachel ist immer da und sonst unsichtbar: Android benutzt
                    // Zeilen wieder, eine weggelassene Fläche bliebe stehen.
                    .card(if (status.isTurn) colors.primaryContainer else colors.background)
                    .padding(horizontal = 8.dp, vertical = 6.dp),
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

    /** Text der Spielleitung in ganzer Länge, die Liste scrollt. */
    @Composable
    private fun Line(text: String, url: String?, style: TextStyle) {
        Box(
            GlanceModifier.fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 2.dp)
                .opens(url)
                .semantics { contentDescription = text },
        ) {
            Text(text, style = style)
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
