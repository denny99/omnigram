package chat.fluffy.fluffychat.widgets

import java.text.NumberFormat
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToLong

/** Zahlen in der Sprache der App. Ohne Android, damit es sich testen lässt. */
class HomeWidgetNumbers(language: String?) {
    private val locale = language?.let { Locale.forLanguageTag(it.replace('_', '-')) }
        ?: Locale.getDefault()

    fun count(value: Int): String = format(value, decimals = 0)

    /** „850 W“, ab 1000 „3,2 kW“. */
    fun watts(value: Double): String {
        // Erst runden, sonst stünde bei 999,6 „1.000 W“ da.
        val watts = value.roundToLong()
        if (abs(watts) < 1000) return format(watts, decimals = 0) + "${NBSP}W"
        return format(tenths(watts / 1000.0), decimals = 1, always = true) + "${NBSP}kW"
    }

    /** „87 %“, im Englischen „87%“. */
    fun percent(value: Double): String =
        NumberFormat.getPercentInstance(locale).format(value.roundToLong() / 100.0)

    /** „21,5°“ */
    fun degrees(value: Double): String = format(tenths(value), decimals = 1) + "°"

    private fun tenths(value: Double) = (value * 10).roundToLong() / 10.0

    private fun format(value: Number, decimals: Int, always: Boolean = false): String =
        NumberFormat.getNumberInstance(locale).apply {
            maximumFractionDigits = decimals
            minimumFractionDigits = if (always) decimals else 0
        }.format(value)

    private companion object {
        /** Zahl und Einheit bleiben in einer Zeile. */
        const val NBSP = '\u00A0'
    }
}
