package chat.fluffy.fluffychat.widgets

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.glance.GlanceId
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.provideContent
import chat.fluffy.fluffychat.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Alle Widgets der App und der Stand, den sie zeigen. */
object HomeWidgets {
    /** Ein neues Widget steht hier, im Manifest und mit einer Datei in res/xml. */
    private val receivers: List<GlanceAppWidgetReceiver> = listOf(ChatListWidgetReceiver())

    private val current = MutableStateFlow<HomeWidgetSnapshot?>(null)
    private val reading = Mutex()

    /**
     * Ein Flow, weil Glance ein Widget nach dem Zeichnen noch knapp eine
     * Minute offen hält: So lange fragt es nicht neu nach, sondern zeichnet
     * nur, was sich hier ändert.
     */
    val snapshot: Flow<HomeWidgetSnapshot> = current.filterNotNull()

    /** Nacheinander, damit nie ein älterer Stand einen neueren überholt. */
    suspend fun refresh(context: Context) = reading.withLock {
        current.value = withContext(Dispatchers.IO) { HomeWidgetStore(context).load() }
    }

    /** Zeichnet alle Widgets, die auf einem Homescreen liegen, neu. */
    suspend fun reload(context: Context) {
        val system = AppWidgetManager.getInstance(context)
        val placed = receivers.flatMap { receiver ->
            system.getAppWidgetIds(ComponentName(context, receiver.javaClass))
                .map { receiver.glanceAppWidget to it }
        }
        if (placed.isEmpty()) return
        refresh(context)
        val glance = GlanceAppWidgetManager(context)
        for ((widget, id) in placed) widget.update(context, glance.getGlanceIdBy(id))
    }
}

/**
 * Grundlage aller Widgets: lädt den Snapshot, hält ihn aktuell und zeigt
 * „nicht angemeldet“ selbst.
 */
abstract class HomeWidget<T : Any> : GlanceAppWidget() {

    /** Läuft im Hintergrund: wählt aus, was gezeigt wird, und lädt die Bilder dazu. */
    protected abstract fun load(snapshot: HomeWidgetSnapshot, images: HomeWidgetImages): T

    @Composable
    protected abstract fun Content(snapshot: HomeWidgetSnapshot, data: T)

    final override suspend fun provideGlance(context: Context, id: GlanceId): Unit =
        coroutineScope {
            HomeWidgets.refresh(context)
            val images = HomeWidgetImages(context)
            val states = HomeWidgets.snapshot
                .map { it to load(it, images) }
                .flowOn(Dispatchers.IO)
                .stateIn(this)
            provideContent {
                val (snapshot, data) = states.collectAsState().value
                CompositionLocalProvider(
                    LocalHomeWidgetColors provides HomeWidgetColors(snapshot),
                ) {
                    HomeWidgetFrame {
                        if (snapshot.loggedIn) {
                            Content(snapshot, data)
                        } else {
                            // Vor der ersten Anmeldung gibt es noch keine Texte der App.
                            HomeWidgetMessage(
                                snapshot.strings["loggedOut"]
                                    ?: context.getString(R.string.home_widget_logged_out),
                            )
                        }
                    }
                }
            }
        }
}
