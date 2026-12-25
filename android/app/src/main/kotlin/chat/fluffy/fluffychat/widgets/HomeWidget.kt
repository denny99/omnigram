package chat.fluffy.fluffychat.widgets

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.datastore.preferences.core.Preferences
import androidx.glance.GlanceId
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.provideContent
import androidx.glance.appwidget.state.getAppWidgetState
import androidx.glance.currentState
import androidx.glance.state.PreferencesGlanceStateDefinition
import chat.fluffy.fluffychat.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/** Alle Widgets der App und der Stand, den sie zeigen. */
object HomeWidgets {
    /** Ein neues Widget steht hier, im Manifest und mit einer Datei in res/xml. */
    private val receivers: List<GlanceAppWidgetReceiver> = listOf(
        ChatListWidgetReceiver(),
        PeopleWidgetReceiver(),
        SpacesWidgetReceiver(),
        UnreadWidgetReceiver(),
        BirthdaysWidgetReceiver(),
        DiceWidgetReceiver(),
        GamingWidgetReceiver(),
        NetworksWidgetReceiver(),
        TableWidgetReceiver(),
        HouseWidgetReceiver(),
    )

    private val current = MutableStateFlow<HomeWidgetSnapshot?>(null)
    private val reading = Mutex()

    /**
     * Ein Flow, weil Glance ein Widget nach dem Zeichnen noch knapp eine
     * Minute offen hält: So lange fragt es nicht neu nach, sondern zeichnet
     * nur, was sich hier ändert.
     */
    val snapshot: Flow<HomeWidgetSnapshot> = current.filterNotNull()

    /** Nacheinander, damit nie ein älterer Stand einen neueren überholt. */
    suspend fun refresh(context: Context): HomeWidgetSnapshot = reading.withLock {
        withContext(Dispatchers.IO) { HomeWidgetStore(context).load() }.also { current.value = it }
    }

    /** Das Widget zu [appWidgetId]; null, wenn es keins dieser App ist. */
    fun widget(context: Context, appWidgetId: Int): HomeWidget<*>? {
        val provider = AppWidgetManager.getInstance(context)
            .getAppWidgetInfo(appWidgetId)?.provider ?: return null
        return receivers.firstOrNull { ComponentName(context, it.javaClass) == provider }
            ?.glanceAppWidget as? HomeWidget<*>
    }

    /**
     * Zeichnet alle Widgets, die auf einem Homescreen liegen, neu, davor die
     * Live-Anzeige des Spieltischs: Sie braucht kein Widget.
     */
    suspend fun reload(context: Context) {
        HomeWidgetTableNotification.update(context, refresh(context))
        val system = AppWidgetManager.getInstance(context)
        val placed = receivers.flatMap { receiver ->
            system.getAppWidgetIds(ComponentName(context, receiver.javaClass))
                .map { receiver.glanceAppWidget to it }
        }
        if (placed.isEmpty()) return
        val glance = GlanceAppWidgetManager(context)
        for ((widget, id) in placed) widget.update(context, glance.getGlanceIdBy(id))
    }
}

/**
 * Grundlage aller Widgets: lädt den Snapshot, hält ihn aktuell und zeigt
 * „nicht angemeldet“ selbst.
 */
abstract class HomeWidget<T : Any> : GlanceAppWidget() {
    final override val stateDefinition = PreferencesGlanceStateDefinition

    /** Nur der Würfel zeigt auch abgemeldet seinen Inhalt. */
    protected open val needsAccount = true

    /**
     * Was man am Widget einstellen kann; null: nichts. Die Auswahl steht dann
     * in [Preferences.choice]. [context] spricht die Sprache der App.
     */
    open fun options(context: Context, snapshot: HomeWidgetSnapshot): HomeWidgetOptions? = null

    /**
     * Läuft im Hintergrund: wählt aus, was gezeigt wird, und lädt die Bilder
     * dazu. [settings] ist der Zustand dieses einen Widgets.
     */
    protected abstract fun load(
        snapshot: HomeWidgetSnapshot,
        settings: Preferences,
        images: HomeWidgetImages,
    ): T

    @Composable
    protected abstract fun Content(snapshot: HomeWidgetSnapshot, data: T)

    final override suspend fun provideGlance(context: Context, id: GlanceId): Unit =
        coroutineScope {
            HomeWidgets.refresh(context)
            val images = HomeWidgetImages(context)
            // Auch die Einstellungen als Flow: Gleich nach dem Ablegen ist das
            // Widget noch offen, eine Änderung kommt dann nur über currentState.
            val settings = MutableStateFlow(getAppWidgetState<Preferences>(context, id))
            val states = combine(HomeWidgets.snapshot, settings) { snapshot, chosen ->
                snapshot to load(snapshot, chosen, images)
            }.flowOn(Dispatchers.IO).stateIn(this)
            provideContent {
                val latest = currentState<Preferences>()
                LaunchedEffect(latest) { settings.value = latest }
                val (snapshot, data) = states.collectAsState().value
                CompositionLocalProvider(
                    LocalHomeWidgetColors provides HomeWidgetColors(snapshot),
                ) {
                    HomeWidgetFrame {
                        if (snapshot.loggedIn || !needsAccount) {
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
