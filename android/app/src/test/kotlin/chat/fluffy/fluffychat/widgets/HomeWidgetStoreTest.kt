package chat.fluffy.fluffychat.widgets

import java.io.File
import java.time.ZoneId
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Liest dieselbe Datei wie die Tests in Dart und Swift. */
class HomeWidgetStoreTest {
    private val fixture = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "test/fixtures/home_widgets/snapshot_v1.json") }
        .first { it.isFile }
        .readText()
    private val snapshot = HomeWidgetSnapshot.parse(fixture)

    @Test
    fun `Kopf, Farben und Texte`() {
        assertTrue(snapshot.loggedIn)
        assertEquals(HomeWidgetPrivacy.FULL, snapshot.privacy)
        assertEquals("de", snapshot.locale)
        assertEquals(1766692800000, snapshot.generatedAt)
        assertEquals(5, snapshot.unreadChats)
        assertEquals(1, snapshot.unreadMentions)
        assertEquals(0xFF435E91.toInt(), snapshot.lightColors["primary"])
        assertEquals(0xFFACC7FF.toInt(), snapshot.darkColors["primary"])
        assertEquals("Neue Nachricht", snapshot.strings["noPreview"])
        assertEquals("mail:post@example.org", snapshot.filters[3].id)
    }

    @Test
    fun `Zeilen mit und ohne Bild, Netz und Vorschau`() {
        val mara = snapshot.chats.first()
        assertEquals("Mara Beispiel", mara.title)
        assertEquals("Bis gleich, ich bringe Kuchen mit", mara.preview)
        assertEquals(1766692620000, mara.time)
        assertEquals(2, mara.unread)
        assertTrue(mara.favourite)
        assertEquals("mara.png", mara.avatar.file)
        assertEquals(
            "com.deltastone.chat-dev://widget/room?id=%21wa-mara%3Aexample.org&client=omnigram",
            mara.url,
        )

        val claude = snapshot.chats[1]
        assertNull(claude.avatar.file)
        assertEquals("CM", claude.avatar.initials)
        assertEquals(0xFFFFD9E2.toInt(), claude.avatar.background)

        assertTrue(snapshot.chats[2].mention)
        assertTrue(snapshot.chats[3].muted)
        // JSON-null darf nie zum Text „null“ werden.
        assertNull(snapshot.chats.first { it.title == "Kim" }.preview)
        assertNull(snapshot.chats.first { it.title == "Arbeitsgruppe" }.network)
        // Keine Zeile fällt weg, auch wenn die gemeinsame Datei wächst.
        val json = JSONObject(fixture)
        assertEquals(json.getJSONArray("chats").length(), snapshot.chats.size)
        assertEquals(json.getJSONArray("people").length(), snapshot.people.size)
        assertEquals(listOf("Mara Beispiel", "Jonas"), snapshot.people.take(2).map { it.title })
    }

    @Test
    fun `die übrigen Abschnitte`() {
        assertEquals(listOf(2, 0), snapshot.spaces.map { it.unread })
        assertEquals(1990, snapshot.birthdays[0].year)
        assertNull(snapshot.birthdays[1].year)
        assertEquals(
            listOf("connected", "disconnected", "connected", "unknown"),
            snapshot.networks.map { it.state },
        )
        assertNull(snapshot.networks.last().checkedAt)
        assertEquals("WhatsApp und Signal öffnen", snapshot.reminder?.title)
        assertEquals(listOf("Counter-Strike 2", null), snapshot.gaming?.friends?.map { it.game })
        assertEquals(listOf("Robin", "Alex"), snapshot.gaming?.voice?.single()?.people)
        val table = snapshot.table!!
        assertEquals("thinking", table.doing)
        assertEquals("Wahrnehmung", table.spotlight?.ask)
        assertTrue(table.heroes[1].values.single().low)
        assertEquals(listOf("vergiftet"), table.heroes[1].conditions)
        assertTrue(table.heroes[2].foe)
        val home = snapshot.home!!
        val status = home.status!!
        assertEquals(3240.0, status.pvWatts!!, 0.0)
        assertEquals(21.5, status.climate.single().current!!, 0.0)
        assertEquals(listOf("Jellyfin"), status.exposed)
        assertEquals("Backup: Restic fertig", home.notice?.text)
    }

    @Test
    fun `Spielrunden am Tisch und in fremden Gruppen`() {
        val tables = snapshot.tables
        assertEquals(JSONObject(fixture).getJSONArray("tables").length(), tables.size)
        // Die Live-Anzeige nimmt dieselbe Runde aus „table“.
        assertEquals(snapshot.table, tables.first { it.kind == HomeWidgetTableKind.STAGE })

        val coup = tables.first { it.title == "Der Coup" }
        assertEquals("omnigram|!coup:example.org", coup.id)
        assertEquals(HomeWidgetTableKind.CHAT, coup.kind)
        assertEquals(1766691720000, coup.updatedAt)
        assertEquals(2, coup.unread)
        assertEquals("Die Tiefgarage", coup.scene)
        assertEquals("Der Wachmann dreht sich um. Was tut ihr?", coup.line)
        assertEquals(
            listOf("Ablenken", "Zum Aufzug rennen", "Den Alarm auslösen"), coup.offer?.options,
        )
        assertTrue(coup.heroes.isEmpty())
        assertNull(coup.spotlight)

        assertNull(tables.first { it.title == "Roadtrip-Horror" }.offer)
        // JSON-null darf nie zum Text „null“ werden.
        assertNull(tables.first().scene)
        assertNull(tables.first().line)
    }

    @Test
    fun `fehlende und fremde Felder stören nicht`() {
        val sparse = HomeWidgetSnapshot.parse(
            """{"version": 1, "state": "ready", "privacy": "names", "neu": {"a": 1}, "home": null,
                "chats": [{"id": "a", "title": "A", "unread": "viele", "neu": 1}, {"title": "ohne ID"}, 7]}""",
        )
        assertTrue(sparse.loggedIn)
        assertEquals(listOf("A"), sparse.chats.map { it.title })
        assertEquals(0, sparse.chats.single().unread)
        assertNull(sparse.chats.single().avatar.background)
        assertNull(sparse.home)
        assertTrue(sparse.strings.isEmpty())
        assertTrue(sparse.tables.isEmpty())
    }

    @Test
    fun `neueres Format, abgemeldet und keine Datei`() {
        assertFalse(HomeWidgetSnapshot.parse(fixture.replace("\"version\": 1", "\"version\": 2")).loggedIn)
        assertFalse(HomeWidgetSnapshot.parse("{").loggedIn)
        assertFalse(HomeWidgetStore(File("gibt-es-nicht")).load().loggedIn)
        val loggedOut = HomeWidgetSnapshot.parse(
            """{"version": 1, "state": "loggedOut", "strings": {"loggedOut": "In Omnigram anmelden"}}""",
        )
        assertFalse(loggedOut.loggedIn)
        assertEquals("In Omnigram anmelden", loggedOut.strings["loggedOut"])
        // Ohne lesbare Angabe gilt der strengste Datenschutz.
        assertEquals(HomeWidgetPrivacy.COUNTS, loggedOut.privacy)
    }

    @Test
    fun `Alter einer Nachricht`() {
        val zone = ZoneId.of("Europe/Berlin")
        val now = 1766692800000 // 25.12.2025, 21:00
        val minute = 60_000L
        fun age(minutes: Long) = HomeWidgetAge.of(now - minutes * minute, now, zone)
        assertEquals(HomeWidgetAge(HomeWidgetAge.Unit.TODAY), age(-3))
        // Heute heißt seit Mitternacht, nicht „in den letzten 24 Stunden“.
        assertEquals(HomeWidgetAge(HomeWidgetAge.Unit.TODAY), age(21 * 60))
        assertEquals(HomeWidgetAge(HomeWidgetAge.Unit.YESTERDAY), age(21 * 60 + 1))
        assertEquals(HomeWidgetAge(HomeWidgetAge.Unit.DAYS, 2), age(47 * 60))
        assertEquals(HomeWidgetAge(HomeWidgetAge.Unit.DATE), age(7 * 24 * 60))
        assertEquals(HomeWidgetAge(HomeWidgetAge.Unit.DATE_WITH_YEAR), age(400L * 24 * 60))
    }
}
