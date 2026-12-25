package chat.fluffy.fluffychat.widgets

import org.junit.Assert.assertEquals
import org.junit.Test

class HomeWidgetNumbersTest {
    private val german = HomeWidgetNumbers("de")
    private val english = HomeWidgetNumbers("en")

    /** Das feste Leerzeichen sieht im Test aus wie ein normales. */
    private fun String.plain() = replace('\u00A0', ' ')

    @Test
    fun `Watt, ab 1000 als kW mit einer Stelle`() {
        assertEquals("0 W", german.watts(0.0).plain())
        assertEquals("0 W", german.watts(-0.4).plain())
        assertEquals("850 W", german.watts(850.0).plain())
        assertEquals("999 W", german.watts(999.4).plain())
        // Erst gerundet, dann die Einheit gewählt.
        assertEquals("1,0 kW", german.watts(999.6).plain())
        assertEquals("3,2 kW", german.watts(3240.0).plain())
        assertEquals("12,3 kW", german.watts(12_345.0).plain())
        assertEquals("-1,5 kW", german.watts(-1500.0).plain())
        assertEquals("3.2 kW", english.watts(3240.0).plain())
        assertEquals("850\u00A0W", german.watts(850.0))
    }

    @Test
    fun `Prozent und Grad in der Sprache der App`() {
        assertEquals("87 %", german.percent(87.0).plain())
        assertEquals("88 %", german.percent(87.5).plain())
        assertEquals("100 %", german.percent(100.0).plain())
        assertEquals("87%", english.percent(87.0))
        assertEquals("21,5°", german.degrees(21.5))
        assertEquals("22°", german.degrees(22.0))
        assertEquals("0°", german.degrees(-0.04))
        assertEquals("21.5°", english.degrees(21.46))
    }

    @Test
    fun `Sprache mit Unterstrich wie in Flutter`() {
        assertEquals("3,2 kW", HomeWidgetNumbers("de_DE").watts(3240.0).plain())
        assertEquals("1.234", HomeWidgetNumbers("de_DE").count(1234))
    }
}
