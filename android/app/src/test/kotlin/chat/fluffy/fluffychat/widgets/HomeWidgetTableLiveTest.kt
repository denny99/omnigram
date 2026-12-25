package chat.fluffy.fluffychat.widgets

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HomeWidgetTableLiveTest {
    private val snapshot = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, "test/fixtures/home_widgets/snapshot_v1.json") }
        .first { it.isFile }
        .let { HomeWidgetSnapshot.parse(it.readText()) }
    private val table = snapshot.table!!

    /** Die letzte Nachricht am Tisch; alle Zeiten sind Minuten danach. */
    private val start = table.updatedAt
    private fun at(minutes: Int) = start + minutes * 60_000L

    private fun snapshotAt(updated: Int) =
        snapshot.copy(table = table.copy(updatedAt = at(updated)))

    private fun HomeWidgetTableLive.next(
        now: Int,
        updated: Int = 0,
        foreground: Boolean = false,
        allowed: Boolean = true,
        snapshot: HomeWidgetSnapshot = snapshotAt(updated),
    ) = snapshot.tableLive(this, at(now), foreground, allowed)

    private val off = HomeWidgetTableLive()
    private val running = off.next(now = 1, foreground = true)

    @Test
    fun `fängt nur bei offener App und frischem Tisch an`() {
        assertEquals(HomeWidgetTableLive(table.url, endsAt = at(60)), running)
        assertTrue(off.next(now = 15, foreground = true).isShown)
        assertEquals(off, off.next(now = 16, foreground = true))
        assertEquals(off, off.next(now = 1))
        assertEquals(off, off.next(now = 1, foreground = true, allowed = false))
    }

    @Test
    fun `läuft im Hintergrund weiter`() {
        assertEquals(at(80), running.next(now = 21, updated = 20).endsAt)
        // Auch ohne Neues am Tisch und nachdem cancelAll() sie weggeräumt hat.
        assertEquals(running, running.next(now = 59))
    }

    @Test
    fun `endet nach einer Stunde Ruhe und fängt im Hintergrund nicht wieder an`() {
        assertEquals(off, running.next(now = 60))
        assertEquals(off, running.next(now = 71, updated = 70))
        assertTrue(running.next(now = 71, updated = 70, foreground = true).isShown)
    }

    @Test
    fun `endet ohne Tisch, ohne Namen, abgemeldet und ohne Erlaubnis`() {
        val gone = listOf(
            snapshot.copy(table = null),
            snapshot.copy(privacy = HomeWidgetPrivacy.COUNTS),
            snapshot.copy(loggedIn = false),
            HomeWidgetSnapshot(),
        )
        for (now in gone) {
            assertEquals(off, running.next(now = 2, foreground = true, snapshot = now))
        }
        assertEquals(off, running.next(now = 2, foreground = true, allowed = false))
        assertTrue(
            running.next(
                now = 2, snapshot = snapshot.copy(privacy = HomeWidgetPrivacy.NAMES),
            ).isShown,
        )
    }

    @Test
    fun `ein anderer Tisch ist ein neuer Anfang`() {
        val other = snapshot.copy(table = table.copy(url = "anderer", updatedAt = at(5)))
        assertEquals(off, running.next(now = 6, snapshot = other))
        assertEquals("anderer", running.next(now = 6, foreground = true, snapshot = other).table)
    }

    @Test
    fun `eine vorgehende Uhr verlängert die Frist nicht`() {
        assertEquals(at(61), off.next(now = 1, updated = 30, foreground = true).endsAt)
    }

    @Test
    fun `weggewischt bleibt sie den ganzen Abend weg`() {
        var state = running.removed(at(10))
        assertEquals(HomeWidgetTableLive(dismissed = start), state)
        // Fünf Stunden Spiel, länger als die Ruhe, die einen Abend beendet.
        for (minutes in 30..300 step 30) {
            state = state.next(now = minutes, updated = minutes, foreground = true)
            assertFalse(state.isShown)
        }
        // Abmelden oder ein fehlender Tisch zählt nicht als neuer Abend.
        state = state.next(now = 301, snapshot = HomeWidgetSnapshot())
        assertFalse(state.next(now = 479, updated = 479, foreground = true).isShown)
        assertTrue(state.next(now = 480, updated = 480, foreground = true).isShown)
    }

    @Test
    fun `abgelaufen ist nicht weggewischt`() {
        assertEquals(off, running.removed(at(60)))
        assertEquals(off, off.removed(at(10)))
        val dismissed = HomeWidgetTableLive(dismissed = start)
        assertEquals(dismissed, dismissed.removed(at(10)))
    }

    @Test
    fun `Inhalt aus dem Snapshot`() {
        val content = snapshot.tableLiveContent(table)
        assertEquals("Das Ödland", content.title)
        assertEquals("Brór ist dran · Wahrnehmung", content.status)
        assertEquals("Brór", content.turn)
        // Der Wolf ist ein Gegner.
        assertEquals(listOf("Brór · HP 18/22", "Lia · HP 4/19"), content.heroes.map { it.text })
        assertEquals(listOf(false, true), content.heroes.map { it.isLow })
    }

    @Test
    fun `sonst was die Spielleitung tut oder dass pausiert ist`() {
        val idle = snapshot.tableLiveContent(table.copy(title = "", spotlight = null))
        assertEquals("Spieltisch", idle.title)
        assertEquals("Spielleitung denkt nach …", idle.status)
        assertNull(idle.turn)
        val paused = snapshot.tableLiveContent(table.copy(paused = true))
        assertEquals("Das Spiel ist pausiert", paused.status)
        assertNull(paused.turn)
    }

    @Test
    fun `höchstens vier Helden, jeder mit seinem Leben`() {
        fun hero(name: String, vararg values: HomeWidgetHeroValue) =
            HomeWidgetHero(name, foe = false, values.toList(), emptyList())

        val armor = HomeWidgetHeroValue("RK", "15", low = false)
        val life = HomeWidgetHeroValue("TP", "9/20", low = false)
        val heroes = listOf(
            hero("Ohne Werte"), hero("A", armor, life), hero("B", armor),
            hero("C", life), hero("D", life), hero("E", life),
        )
        assertEquals(
            listOf("A · TP 9/20", "B · RK 15", "C · TP 9/20", "D · TP 9/20"),
            snapshot.tableLiveContent(table.copy(heroes = heroes)).heroes.map { it.text },
        )
    }
}
