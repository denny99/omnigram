package chat.fluffy.fluffychat.widgets

import androidx.datastore.preferences.core.mutablePreferencesOf
import androidx.datastore.preferences.core.stringPreferencesKey
import java.io.File
import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeWidgetSelectionTest {
    private val snapshot = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "test/fixtures/home_widgets/snapshot_v1.json") }
        .first { it.isFile }
        .let { HomeWidgetSnapshot.parse(it.readText()) }

    private fun titles(id: String) = snapshot.chatsIn(snapshot.filter(id)).map { it.title }
    private fun unread(id: String) = snapshot.unreadIn(snapshot.filter(id))

    @Test
    fun `Filter der Chatliste`() {
        assertEquals(snapshot.chats.size, titles("all").size)
        assertEquals(5, unread("all"))
        assertEquals(
            listOf(
                "Mara Beispiel", "Claude · messenger", "Familie Beispiel", "Kim",
                "Rechnung Dezember",
            ),
            titles("unread"),
        )
        assertEquals(5, unread("unread"))
        assertEquals(listOf("Rechnung Dezember"), titles("mail:post@example.org"))
        assertEquals(listOf("Claude · messenger"), titles("claude"))
        assertEquals(
            listOf("Mara Beispiel", "Familie Beispiel"),
            titles("space:omnigram|!familie:example.org"),
        )
        assertEquals(2, unread("space:omnigram|!familie:example.org"))
    }

    @Test
    fun `verschwundener oder kein Filter ist Alle`() {
        assertEquals("Alle", snapshot.filter("space:weg").title)
        assertEquals("Alle", snapshot.filter(null).title)
        assertEquals("all", HomeWidgetSnapshot().filter("mail").id)
    }

    @Test
    fun `Auswahl in ihrer Reihenfolge, niemand rückt nach`() {
        val people = snapshot.people
        val (mara, jonas) = people.map { it.id }
        assertEquals(people, people.chosen(emptyList()) { it.id })
        assertEquals(
            listOf("Jonas", "Mara Beispiel"),
            people.chosen(listOf(jonas, "weg", mara)) { it.id }.map { it.title },
        )
        assertTrue(people.chosen(listOf("weg")) { it.id }.isEmpty())
    }

    @Test
    fun `Auswahl im Zustand des Widgets`() {
        val settings = mutablePreferencesOf()
        assertTrue(settings.choice.isEmpty())
        settings.choose(listOf("omnigram|!b:example.org", "a\"\n,"))
        assertEquals(listOf("omnigram|!b:example.org", "a\"\n,"), settings.choice)
        settings[stringPreferencesKey("choice")] = "kaputt"
        assertTrue(settings.choice.isEmpty())
    }

    @Test
    fun `der eine ungelesene Chat`() {
        val (mara, claude) = snapshot.chats
        val read = mara.copy(unread = 0)
        assertNull(snapshot.onlyUnread())
        assertEquals(
            claude,
            snapshot.copy(unreadChats = 1, chats = listOf(read, claude)).onlyUnread(),
        )
        // Ein stummer Chat mit neuer Nachricht zählt nicht mit.
        val muted = mara.copy(muted = true)
        assertEquals(
            claude,
            snapshot.copy(unreadChats = 1, chats = listOf(muted, claude)).onlyUnread(),
        )
        assertNull(snapshot.copy(unreadChats = 1, chats = emptyList()).onlyUnread())
        assertNull(snapshot.copy(unreadChats = 2, chats = listOf(claude)).onlyUnread())
    }

    @Test
    fun `Würfel bleibt in seinen Grenzen und merkt sich die letzten Würfe`() {
        val random = Random(1)
        for (sides in HomeWidgetDice.SIDES) {
            val rolled = List(2000) { HomeWidgetDice(sides).roll(random).rolls.single() }
            assertEquals((1..sides).toSet(), rolled.toSet())
        }
        val dice = HomeWidgetDice(20, listOf(20, 3, 3, 1)).roll(random)
        assertEquals(listOf(20, 3, 3), dice.rolls.drop(1))
        assertEquals(dice, HomeWidgetDice.decode(dice.encode(), 20))
        assertEquals(HomeWidgetDice(6), HomeWidgetDice.decode(dice.encode(), 6))
        assertEquals(HomeWidgetDice(20), HomeWidgetDice.decode(HomeWidgetDice(20).encode(), 20))
        assertEquals(HomeWidgetDice(20), HomeWidgetDice.decode(null, 20))
        assertTrue(HomeWidgetDice(20, listOf(20)).isCritical)
        assertTrue(HomeWidgetDice(20, listOf(1)).isFumble)
        assertFalse(HomeWidgetDice(6, listOf(1)).isFumble)
        assertFalse(HomeWidgetDice(20).isFumble)
    }

    @Test
    fun `getrennte Netze zuerst, nie geprüfte sind unbekannt`() {
        assertEquals(
            listOf("signal", "googlechat", "whatsapp", "discord"),
            snapshot.networks.sortedBy { it.shownState }.map { it.id },
        )
        fun network(state: String, checkedAt: Long? = 1) =
            HomeWidgetNetwork("a", "A", null, state, checkedAt)
        assertEquals(HomeWidgetNetworkState.UNKNOWN, network("connected", null).shownState)
        assertEquals(HomeWidgetNetworkState.UNKNOWN, network("neu").shownState)
        assertTrue(listOf(network("connected"), network("connected")).allConnected())
        assertFalse(listOf(network("connected"), network("unknown")).allConnected())
        assertFalse(emptyList<HomeWidgetNetwork>().allConnected())
    }

    @Test
    fun `nur wer spielt, und nur TeamSpeak zum Beitreten`() {
        val gaming = snapshot.gaming!!
        assertEquals(listOf("Robin"), gaming.playing.map { it.title })
        assertTrue(isTeamspeakLink(gaming.voice.single().joinUrl))
        for (url in listOf(null, "", "https://example.org", "tel:110", "ts3server:x", " ts3server://x")) {
            assertFalse("$url", isTeamspeakLink(url))
        }
    }

    @Test
    fun `Spieltisch, pausiert vor dran vor Spielleitung`() {
        val table = snapshot.table!!
        val turn = HomeWidgetTableStatus("Brór ist dran", "Wahrnehmung", isTurn = true)
        assertEquals(turn, snapshot.statusOf(table))
        assertEquals("Das Spiel ist pausiert", snapshot.statusOf(table.copy(paused = true))?.text)
        val idle = table.copy(spotlight = null)
        assertEquals("Spielleitung denkt nach …", snapshot.statusOf(idle)?.text)
        assertNull(snapshot.statusOf(idle.copy(doing = "")))
        assertNull(snapshot.statusOf(idle.copy(doing = "neu")))
        assertNull(snapshot.statusOf(idle.copy(doing = null)))
    }

    private val stage = snapshot.tables.first { it.kind == HomeWidgetTableKind.STAGE }
    private val coup = snapshot.tables.first { it.offer != null }
    private val roadtrip = snapshot.tables.last()

    private fun view(
        vararg tables: HomeWidgetTable,
        choice: String? = null,
        minutes: Long = 0,
        privacy: HomeWidgetPrivacy = HomeWidgetPrivacy.FULL,
    ) = snapshot.copy(tables = tables.toList(), privacy = privacy)
        .tableView(choice, stage.updatedAt + minutes * 60_000)

    @Test
    fun `gewählte Runde im Detail, für eine verschwundene rückt keine nach`() {
        val detail = HomeWidgetTableView.Detail(roadtrip)
        assertEquals(detail, view(stage, coup, roadtrip, choice = roadtrip.id))
        val gone = HomeWidgetTableView.Message("gone")
        assertEquals(gone, view(stage, coup, choice = roadtrip.id))
        assertEquals(gone, view(coup, choice = roadtrip.id))
        assertEquals(gone, view(choice = roadtrip.id))
    }

    @Test
    fun `alle Runden als Übersicht, eine einzige im Detail`() {
        val overview = HomeWidgetTableView.Overview(listOf(coup, roadtrip))
        assertEquals(overview, view(coup, roadtrip))
        assertEquals(overview, view(coup, roadtrip, choice = HOME_WIDGET_TABLES_ALL))
        assertEquals(HomeWidgetTableView.Detail(coup), view(coup))
        assertEquals(HomeWidgetTableView.Detail(stage), view(stage, minutes = 600))
        assertEquals(HomeWidgetTableView.Message("noTable"), view())
    }

    @Test
    fun `ein laufender Spielabend geht der Übersicht vor`() {
        val detail = HomeWidgetTableView.Detail(stage)
        assertEquals(detail, view(stage, coup))
        assertEquals(detail, view(stage, coup, choice = HOME_WIDGET_TABLES_ALL, minutes = 60))
        // Die Uhr des Servers kann vorgehen.
        assertEquals(detail, view(stage, coup, minutes = -3))
        assertEquals(HomeWidgetTableView.Overview(listOf(stage, coup)), view(stage, coup, minutes = 61))
        // Auch wenn in der anderen Runde gerade jemand geschrieben hat.
        assertEquals(detail, view(coup, stage))

        val heroless = stage.copy(heroes = emptyList())
        assertEquals(HomeWidgetTableView.Detail(heroless), view(heroless, coup))
        val idle = heroless.copy(spotlight = null)
        assertEquals(HomeWidgetTableView.Overview(listOf(idle, coup)), view(idle, coup))
    }

    @Test
    fun `ohne Namen bleibt auch die gewählte Runde verborgen`() {
        val hidden = HomeWidgetTableView.Message("hidden")
        assertEquals(hidden, view(privacy = HomeWidgetPrivacy.COUNTS))
        assertEquals(hidden, view(choice = coup.id, privacy = HomeWidgetPrivacy.COUNTS))
        assertEquals(hidden, view(coup, choice = coup.id, privacy = HomeWidgetPrivacy.COUNTS))
    }

    @Test
    fun `Zeile einer Runde, Angebot vor Stand vor Text vor Szene`() {
        val offer = HomeWidgetTableSummary("Ihr habt die Wahl", isOffer = true)
        assertEquals(offer, snapshot.summaryOf(coup))
        // „Nur Namen“: Dass eine Wahl wartet, ist kein Text aus dem Chat.
        val names = coup.copy(scene = null, line = null, offer = HomeWidgetOffer(emptyList()))
        assertEquals(offer, snapshot.summaryOf(names))
        assertNull(snapshot.summaryOf(names.copy(offer = null)))

        assertEquals("Brór ist dran · Wahrnehmung", snapshot.summaryOf(stage)?.text)
        assertEquals(
            "Spielleitung denkt nach …", snapshot.summaryOf(stage.copy(spotlight = null))?.text,
        )
        assertEquals(
            HomeWidgetTableSummary("Im Rückspiegel geht ein Licht an."),
            snapshot.summaryOf(roadtrip),
        )
        assertEquals("Meile 47", snapshot.summaryOf(roadtrip.copy(line = null))?.text)
    }

    @Test
    fun `im Detail steht oben das Angebot, sonst der Stand am Tisch`() {
        val offer = HomeWidgetTableStatus("Ihr habt die Wahl", isTurn = true)
        assertEquals(offer, snapshot.detailStatusOf(coup))
        val names = coup.copy(scene = null, line = null, offer = HomeWidgetOffer(emptyList()))
        assertEquals(offer, snapshot.detailStatusOf(names))
        assertNull(snapshot.detailStatusOf(roadtrip))
        assertEquals(snapshot.statusOf(stage), snapshot.detailStatusOf(stage))
    }

    @Test
    fun `niedriges Leben fällt nie aus der Auswahl`() {
        fun value(label: String, low: Boolean = false) = HomeWidgetHeroValue(label, "1", low)
        val hero = HomeWidgetHero(
            "Lia", foe = false, listOf(value("AC"), value("MP"), value("HP", low = true)), listOf(),
        )
        assertEquals(listOf("HP"), hero.shownValues(1).map { it.label })
        assertEquals(listOf("AC", "HP"), hero.shownValues(2).map { it.label })
        assertEquals(listOf("AC", "MP", "HP"), hero.shownValues(9).map { it.label })
    }

    @Test
    fun `ein leerer Hausstatus zählt nicht`() {
        val home = snapshot.home!!
        assertEquals(home.status, home.knownStatus)
        val empty = HomeWidgetHomeStatus(1, null, null, listOf(), listOf(), listOf(), listOf())
        assertNull(home.copy(status = empty).knownStatus)
        assertEquals(0.0, home.copy(status = empty.copy(pvWatts = 0.0)).knownStatus?.pvWatts)
    }
}
