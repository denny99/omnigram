package chat.fluffy.fluffychat.widgets

import android.content.Context
import java.io.File
import java.io.IOException
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * Der Snapshot, den die App für die Homescreen-Widgets schreibt
 * (docs/HOME_WIDGETS.md). Alles darin ist fertig übersetzt und gerechnet, hier
 * wird nur gelesen. Nachträge aus Pushes führt Dart selbst zusammen.
 */
class HomeWidgetStore(val directory: File) {

    constructor(context: Context) : this(directory(context))

    /** Ohne lesbare Datei oder mit einem neueren Format „nicht angemeldet“. */
    fun load(): HomeWidgetSnapshot = try {
        HomeWidgetSnapshot.parse(File(directory, "snapshot.json").readText())
    } catch (_: IOException) {
        HomeWidgetSnapshot()
    }

    fun avatar(name: String) = File(directory, "avatars/$name")

    /** [name] mit Endung, wie in [HomeWidgetNetwork.logo]. */
    fun logo(name: String) = File(directory, "logos/$name")

    companion object {
        fun directory(context: Context) = File(context.filesDir, "widgets")
    }
}

/** Zeiten sind Millisekunden seit Epoch, Farben ARGB. */
data class HomeWidgetSnapshot(
    val loggedIn: Boolean = false,
    val privacy: HomeWidgetPrivacy = HomeWidgetPrivacy.COUNTS,
    val generatedAt: Long = 0,
    val locale: String? = null,
    val lightColors: Map<String, Int> = emptyMap(),
    val darkColors: Map<String, Int> = emptyMap(),
    val strings: Map<String, String> = emptyMap(),
    val unreadChats: Int = 0,
    val unreadMentions: Int = 0,
    val filters: List<HomeWidgetFilter> = emptyList(),
    val chats: List<HomeWidgetRow> = emptyList(),
    val people: List<HomeWidgetRow> = emptyList(),
    val spaces: List<HomeWidgetSpace> = emptyList(),
    val birthdays: List<HomeWidgetBirthday> = emptyList(),
    val networks: List<HomeWidgetNetwork> = emptyList(),
    val reminder: HomeWidgetReminder? = null,
    val gaming: HomeWidgetGaming? = null,
    /** Alle Spielrunden, die mit der neuesten Nachricht zuerst. */
    val tables: List<HomeWidgetTable> = emptyList(),
    /** Die Runde für die Live-Anzeige, das Widget nimmt [tables]. */
    val table: HomeWidgetTable? = null,
    val home: HomeWidgetHome? = null,
) {
    companion object {
        private const val VERSION = 1

        fun parse(text: String): HomeWidgetSnapshot {
            val json = try {
                JSONObject(text)
            } catch (_: JSONException) {
                return HomeWidgetSnapshot()
            }
            if ((json.int("version") ?: VERSION) > VERSION) return HomeWidgetSnapshot()
            val colors = json.child("colors")
            val unread = json.child("unread")
            return HomeWidgetSnapshot(
                loggedIn = json.text("state") == "ready",
                privacy = HomeWidgetPrivacy.of(json.text("privacy")),
                generatedAt = json.long("generatedAt") ?: 0,
                locale = json.text("locale"),
                lightColors = colors?.child("light").colors(),
                darkColors = colors?.child("dark").colors(),
                strings = json.child("strings").values { text(it) },
                unreadChats = unread?.int("chats") ?: 0,
                unreadMentions = unread?.int("mentions") ?: 0,
                filters = json.children("filters") {
                    HomeWidgetFilter(it.text("id") ?: return@children null, it.title())
                },
                chats = json.children("chats", ::row),
                people = json.children("people", ::row),
                spaces = json.children("spaces") {
                    HomeWidgetSpace(
                        id = it.text("id") ?: return@children null,
                        title = it.title(),
                        unread = it.int("unread") ?: 0,
                        avatar = it.avatar(),
                        url = it.text("url"),
                    )
                },
                birthdays = json.children("birthdays") {
                    HomeWidgetBirthday(
                        title = it.title(),
                        month = it.int("month") ?: return@children null,
                        day = it.int("day") ?: return@children null,
                        year = it.int("year"),
                        avatar = it.avatar(),
                        url = it.text("url"),
                    )
                },
                networks = json.children("networks") {
                    HomeWidgetNetwork(
                        id = it.text("id") ?: return@children null,
                        title = it.title(),
                        logo = it.text("logo"),
                        state = it.text("state") ?: "unknown",
                        checkedAt = it.long("checkedAt"),
                    )
                },
                reminder = json.child("reminder")?.let {
                    HomeWidgetReminder(it.title(), it.long("time") ?: return@let null)
                },
                gaming = json.child("gaming")?.let(::gaming),
                tables = json.children("tables", ::table),
                table = json.child("table")?.let(::table),
                home = json.child("home")?.let(::home),
            )
        }

        private fun row(json: JSONObject): HomeWidgetRow? = HomeWidgetRow(
            id = json.text("id") ?: return null,
            title = json.title(),
            preview = json.text("preview"),
            time = json.long("time") ?: 0,
            unread = json.int("unread") ?: 0,
            mention = json.flag("mention"),
            muted = json.flag("muted"),
            favourite = json.flag("favourite"),
            network = json.text("network"),
            filters = json.texts("filters"),
            avatar = json.avatar(),
            url = json.text("url"),
        )

        private fun gaming(json: JSONObject) = HomeWidgetGaming(
            updatedAt = json.long("updatedAt") ?: 0,
            friends = json.children("friends") {
                HomeWidgetFriend(it.title(), it.text("game"), it.avatar(), it.text("url"))
            },
            voice = json.children("voice") {
                HomeWidgetVoice(it.title(), it.texts("people"), it.text("url"), it.text("joinUrl"))
            },
        )

        private fun table(json: JSONObject) = HomeWidgetTable(
            // Wie die ID einer Zeile: Derselbe Raum kann in zwei Konten sein.
            id = "${json.text("client").orEmpty()}|${json.text("roomId").orEmpty()}",
            kind = HomeWidgetTableKind.of(json.text("kind")),
            title = json.title(),
            url = json.text("url"),
            updatedAt = json.long("updatedAt") ?: 0,
            unread = json.int("unread") ?: 0,
            paused = json.flag("paused"),
            doing = json.text("doing"),
            spotlight = json.child("spotlight")?.let {
                HomeWidgetSpotlight(it.text("who") ?: "", it.text("ask"))
            },
            heroes = json.children("heroes") { hero ->
                HomeWidgetHero(
                    name = hero.text("name") ?: return@children null,
                    foe = hero.flag("foe"),
                    values = hero.children("values") {
                        HomeWidgetHeroValue(
                            it.text("label") ?: "", it.text("value") ?: "", it.flag("low"),
                        )
                    },
                    conditions = hero.texts("conditions"),
                )
            },
            scene = json.text("scene"),
            line = json.text("line"),
            offer = json.child("offer")?.let { HomeWidgetOffer(it.texts("options")) },
        )

        private fun home(json: JSONObject) = HomeWidgetHome(
            url = json.text("url"),
            notice = json.child("notice")?.let {
                HomeWidgetNotice(it.text("text"), it.long("time") ?: 0, it.text("url"))
            },
            status = json.child("status")?.let { status ->
                HomeWidgetHomeStatus(
                    updatedAt = status.long("updatedAt") ?: 0,
                    pvWatts = status.double("pvWatts"),
                    batteryPercent = status.double("batteryPercent"),
                    lightsOn = status.texts("lightsOn"),
                    coversOpen = status.texts("coversOpen"),
                    climate = status.children("climate") {
                        HomeWidgetClimate(
                            it.text("name") ?: return@children null,
                            it.double("current"),
                            it.double("target"),
                        )
                    },
                    exposed = status.texts("exposed"),
                )
            },
        )
    }
}

enum class HomeWidgetPrivacy {
    FULL, NAMES, COUNTS;

    companion object {
        /** Unbekanntes gilt als das Strengste, wie auf dem iPhone. */
        fun of(value: String?) = when (value) {
            "full" -> FULL
            "names" -> NAMES
            else -> COUNTS
        }
    }
}

data class HomeWidgetFilter(val id: String, val title: String)

/** Bild oder, wenn es fehlt, Buchstaben auf [background]. */
data class HomeWidgetAvatar(
    val file: String?,
    val initials: String,
    /** null: primaryContainer/onPrimaryContainer. */
    val background: Int?,
    val foreground: Int?,
)

data class HomeWidgetRow(
    val id: String,
    val title: String,
    val preview: String?,
    val time: Long,
    val unread: Int,
    val mention: Boolean,
    val muted: Boolean,
    val favourite: Boolean,
    val network: String?,
    val filters: List<String>,
    val avatar: HomeWidgetAvatar,
    val url: String?,
)

data class HomeWidgetSpace(
    val id: String,
    val title: String,
    val unread: Int,
    val avatar: HomeWidgetAvatar,
    val url: String?,
)

data class HomeWidgetBirthday(
    val title: String,
    val month: Int,
    val day: Int,
    val year: Int?,
    val avatar: HomeWidgetAvatar,
    val url: String?,
)

data class HomeWidgetNetwork(
    val id: String,
    val title: String,
    val logo: String?,
    /** `connected`, `disconnected` oder `unknown`; Schlüssel in den Texten. */
    val state: String,
    val checkedAt: Long?,
)

data class HomeWidgetReminder(val title: String, val time: Long)

data class HomeWidgetGaming(
    val updatedAt: Long,
    val friends: List<HomeWidgetFriend>,
    val voice: List<HomeWidgetVoice>,
)

data class HomeWidgetFriend(
    val title: String,
    /** null: spielt gerade nicht. */
    val game: String?,
    val avatar: HomeWidgetAvatar,
    val url: String?,
)

data class HomeWidgetVoice(
    val title: String,
    val people: List<String>,
    val url: String?,
    val joinUrl: String?,
)

enum class HomeWidgetTableKind {
    /** Eigener Raum der D&D-Bridge, mit Helden und Werten. */
    STAGE,

    /** Runde in der Gruppe eines anderen Netzes: nur, was geschrieben steht. */
    CHAT;

    companion object {
        fun of(value: String?) = if (value == "chat") CHAT else STAGE
    }
}

data class HomeWidgetTable(
    val id: String,
    val kind: HomeWidgetTableKind,
    val title: String,
    val url: String?,
    val updatedAt: Long,
    val unread: Int,
    val paused: Boolean,
    val doing: String?,
    val spotlight: HomeWidgetSpotlight?,
    val heroes: List<HomeWidgetHero>,
    val scene: String?,
    /** Das Letzte von der Spielleitung, bei einem [offer] die Frage. */
    val line: String?,
    val offer: HomeWidgetOffer?,
)

/** Die Spielleitung wartet auf eine Wahl; [options] ist leer, wenn Text nicht gezeigt werden darf. */
data class HomeWidgetOffer(val options: List<String>)

data class HomeWidgetSpotlight(val who: String, val ask: String?)

data class HomeWidgetHero(
    val name: String,
    val foe: Boolean,
    val values: List<HomeWidgetHeroValue>,
    val conditions: List<String>,
)

data class HomeWidgetHeroValue(val label: String, val value: String, val low: Boolean)

data class HomeWidgetHome(
    val url: String?,
    val notice: HomeWidgetNotice?,
    val status: HomeWidgetHomeStatus?,
)

/** [text] fehlt, wenn Inhalte nicht gezeigt werden dürfen. */
data class HomeWidgetNotice(val text: String?, val time: Long, val url: String?)

data class HomeWidgetHomeStatus(
    val updatedAt: Long,
    val pvWatts: Double?,
    val batteryPercent: Double?,
    val lightsOn: List<String>,
    val coversOpen: List<String>,
    val climate: List<HomeWidgetClimate>,
    val exposed: List<String>,
)

data class HomeWidgetClimate(val name: String, val current: Double?, val target: Double?)

// Lesen ohne die opt…-Methoden: optString macht auf Android aus einem JSON-null
// den Text „null“, und getInt wirft bei fremden Typen.

private fun JSONObject.text(key: String) = opt(key) as? String
private fun JSONObject.int(key: String) = (opt(key) as? Number)?.toInt()
private fun JSONObject.long(key: String) = (opt(key) as? Number)?.toLong()
private fun JSONObject.double(key: String) = (opt(key) as? Number)?.toDouble()
private fun JSONObject.flag(key: String) = opt(key) == true
private fun JSONObject.child(key: String) = opt(key) as? JSONObject

private fun JSONObject.items(key: String): List<Any?> {
    val array = opt(key) as? JSONArray ?: return emptyList()
    return List(array.length()) { array.opt(it) }
}

private fun JSONObject.texts(key: String) = items(key).filterIsInstance<String>()

/** Einträge, für die [read] null liefert, fallen weg. */
private inline fun <T : Any> JSONObject.children(key: String, read: (JSONObject) -> T?): List<T> =
    items(key).filterIsInstance<JSONObject>().mapNotNull(read)

private inline fun <T : Any> JSONObject?.values(
    read: JSONObject.(String) -> T?,
): Map<String, T> = buildMap {
    this@values?.keys()?.forEach { key -> this@values.read(key)?.let { put(key, it) } }
}

private fun JSONObject.title() = text("title") ?: ""

private fun JSONObject.avatar(): HomeWidgetAvatar {
    val tint = child("tint")
    return HomeWidgetAvatar(
        file = text("avatar"),
        initials = text("initials") ?: "",
        background = tint?.color("background"),
        foreground = tint?.color("foreground"),
    )
}

private fun JSONObject?.colors() = values { color(it) }

/** `#RRGGBB` als deckendes ARGB. */
private fun JSONObject.color(key: String): Int? {
    val hex = text(key)?.takeIf { it.length == 7 && it[0] == '#' } ?: return null
    return hex.substring(1).toIntOrNull(16)?.or(0xFF shl 24)
}
