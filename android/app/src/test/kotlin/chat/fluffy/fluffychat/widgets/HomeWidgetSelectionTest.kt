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
}
