package chat.fluffy.fluffychat.widgets

import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class HomeWidgetNextBirthdayTest {
    private fun birthday(month: Int, day: Int, year: Int? = null, title: String = "") =
        HomeWidgetBirthday(title, month, day, year, HomeWidgetAvatar(null, "", null, null), null)

    private fun next(birthday: HomeWidgetBirthday, today: String) =
        HomeWidgetNextBirthday.of(birthday, LocalDate.parse(today))

    @Test
    fun `heute, morgen und in ein paar Tagen`() {
        val jonas = birthday(12, 27, 1990)
        assertEquals(0, next(jonas, "2026-12-27")!!.days)
        assertEquals(1, next(jonas, "2026-12-26")!!.days)
        assertEquals(3, next(jonas, "2026-12-24")!!.days)
        assertEquals(36, next(jonas, "2026-12-27")!!.age)
    }

    @Test
    fun `vorbei heißt nächstes Jahr, auch über Silvester`() {
        val jonas = next(birthday(12, 27, 1990), "2026-12-28")!!
        assertEquals(LocalDate.of(2027, 12, 27), jonas.date)
        assertEquals(37, jonas.age)
        assertEquals(3, next(birthday(1, 2), "2026-12-30")!!.days)
    }

    @Test
    fun `29 Februar ohne Schaltjahr am 28`() {
        val leap = birthday(2, 29, 2000)
        assertEquals(LocalDate.of(2027, 2, 28), next(leap, "2027-02-27")!!.date)
        assertEquals(0, next(leap, "2027-02-28")!!.days)
        assertEquals(LocalDate.of(2028, 2, 29), next(leap, "2027-03-01")!!.date)
        assertEquals(1, next(leap, "2028-02-28")!!.days)
        assertEquals(28, next(leap, "2028-02-29")!!.age)
    }

    @Test
    fun `kein Alter ohne Jahr oder mit einem unsinnigen`() {
        assertNull(next(birthday(5, 1), "2026-04-01")!!.age)
        assertNull(next(birthday(5, 1, 2026), "2026-04-01")!!.age)
    }

    @Test
    fun `aus einem alten Snapshot neu sortiert, Unsinn fällt weg`() {
        val list = listOf(
            birthday(12, 27, title = "vorbei"),
            birthday(13, 1, title = "kein Monat"),
            birthday(2, 29, title = "Februar"),
            birthday(1, 5, title = "Januar"),
            birthday(1, 0, title = "kein Tag"),
        )
        assertEquals(
            listOf("Januar", "Februar", "vorbei"),
            HomeWidgetNextBirthday.all(list, LocalDate.of(2026, 12, 28)).map { it.birthday.title },
        )
    }
}
