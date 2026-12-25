package chat.fluffy.fluffychat.widgets

import android.content.Context
import android.content.res.Configuration
import androidx.annotation.StringRes
import androidx.datastore.preferences.core.MutablePreferences
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.stringPreferencesKey
import java.util.Locale
import org.json.JSONArray
import org.json.JSONException

/** Was man an einem Widget einstellen kann; HomeWidgetConfigureActivity zeigt es als Liste. */
class HomeWidgetOptions(
    @param:StringRes val title: Int,
    @param:StringRes val hint: Int,
    val items: List<HomeWidgetOption>,
    /** Angekreuzt, solange nichts oder etwas Verschwundenes gewählt ist. */
    val default: String? = null,
    /** Mehr als einer: Kästchen und „Fertig“, sonst wählt ein Tippen gleich. */
    val max: Int = 1,
)

data class HomeWidgetOption(val id: String, val title: String)

private val CHOICE = stringPreferencesKey("choice")

/**
 * Die gewählten IDs in der Reihenfolge, in der sie gewählt wurden; leer heißt
 * nichts eingestellt. Als Liste, denn ein String-Set hat keine Reihenfolge, und
 * Gesichter sollen ihren Platz behalten.
 */
val Preferences.choice: List<String>
    get() = try {
        JSONArray(this[CHOICE] ?: "[]").let { ids -> List(ids.length()) { ids.getString(it) } }
    } catch (_: JSONException) {
        emptyList()
    }

fun MutablePreferences.choose(ids: List<String>) {
    this[CHOICE] = JSONArray(ids).toString()
}

/**
 * [context] in der Sprache der App, für die wenigen Texte, die nicht im
 * Snapshot stehen. Sie kann eine andere sein als die des Systems.
 */
fun HomeWidgetSnapshot.localized(context: Context): Context {
    val tag = locale ?: return context
    val configuration = Configuration(context.resources.configuration)
    configuration.setLocale(Locale.forLanguageTag(tag.replace('_', '-')))
    return context.createConfigurationContext(configuration)
}
