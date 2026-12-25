package chat.fluffy.fluffychat.widgets

import android.icu.text.DateFormat
import android.icu.text.DisplayContext
import android.icu.text.RelativeDateTimeFormatter
import android.icu.text.RelativeDateTimeFormatter.AbsoluteUnit
import android.icu.text.RelativeDateTimeFormatter.Direction
import android.icu.text.RelativeDateTimeFormatter.RelativeUnit
import android.icu.util.ULocale
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import java.util.Date
import java.util.Locale

/**
 * Wie eine Zeit dasteht. Heute die Uhrzeit, nicht „vor 5 Min.“: Ohne neue Daten
 * zeichnet Android ein Widget nur alle 30 Minuten neu, „jetzt“ stünde so lange da.
 */
internal data class HomeWidgetAge(val unit: Unit, val count: Int = 0) {
    enum class Unit { TODAY, YESTERDAY, DAYS, DATE, DATE_WITH_YEAR }

    companion object {
        fun of(time: Long, now: Long, zone: ZoneId = ZoneId.systemDefault()): HomeWidgetAge {
            val day = Instant.ofEpochMilli(time).atZone(zone).toLocalDate()
            val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
            val days = ChronoUnit.DAYS.between(day, today)
            return when {
                // Auch „in der Zukunft“, wenn die Uhren nicht ganz gleich gehen.
                days <= 0 -> HomeWidgetAge(Unit.TODAY)
                days == 1L -> HomeWidgetAge(Unit.YESTERDAY)
                days < 7 -> HomeWidgetAge(Unit.DAYS, days.toInt())
                day.year == today.year -> HomeWidgetAge(Unit.DATE)
                else -> HomeWidgetAge(Unit.DATE_WITH_YEAR)
            }
        }
    }
}

/**
 * Zeiten in der Sprache der App. Nicht mit DateUtils, das kennt nur die
 * Sprache des Systems.
 */
class HomeWidgetTime(snapshot: HomeWidgetSnapshot) {
    private val locale = snapshot.locale
        ?.let { ULocale.forLanguageTag(it.replace('_', '-')) }
        ?: ULocale.forLocale(Locale.getDefault())
    private val relative = RelativeDateTimeFormatter.getInstance(
        locale, null, RelativeDateTimeFormatter.Style.SHORT, DisplayContext.CAPITALIZATION_NONE,
    )

    /** „21:00“, „gestern“, „vor 3 Tagen“, „27. Dez.“ */
    fun since(time: Long, now: Long = System.currentTimeMillis()): String {
        val age = HomeWidgetAge.of(time, now)
        return when (age.unit) {
            HomeWidgetAge.Unit.TODAY -> date(time, DateFormat.HOUR_MINUTE)
            HomeWidgetAge.Unit.YESTERDAY -> relative.format(Direction.LAST, AbsoluteUnit.DAY)
            HomeWidgetAge.Unit.DAYS ->
                relative.format(age.count.toDouble(), Direction.LAST, RelativeUnit.DAYS)
            HomeWidgetAge.Unit.DATE -> date(time, DateFormat.ABBR_MONTH_DAY)
            HomeWidgetAge.Unit.DATE_WITH_YEAR -> date(time, DateFormat.YEAR_NUM_MONTH_DAY)
        }
    }

    /** „heute“, „morgen“, „in 3 Tagen“. */
    fun until(days: Int): String = when (days) {
        0 -> relative.format(Direction.THIS, AbsoluteUnit.DAY)
        1 -> relative.format(Direction.NEXT, AbsoluteUnit.DAY)
        else -> relative.format(days.toDouble(), Direction.NEXT, RelativeUnit.DAYS)
    }

    /** „27. Dez.“ */
    fun date(day: LocalDate): String {
        val noon = day.atTime(12, 0).atZone(ZoneId.systemDefault())
        return date(noon.toInstant().toEpochMilli(), DateFormat.ABBR_MONTH_DAY)
    }

    /** „21:00“, an einem anderen Tag mit Datum davor. */
    fun clock(time: Long, now: Long = System.currentTimeMillis()): String {
        val zone = ZoneId.systemDefault()
        val isToday = Instant.ofEpochMilli(time).atZone(zone).toLocalDate() ==
            Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
        return date(
            time,
            if (isToday) DateFormat.HOUR_MINUTE else DateFormat.ABBR_MONTH_DAY + DateFormat.HOUR_MINUTE,
        )
    }

    private fun date(time: Long, skeleton: String) =
        DateFormat.getInstanceForSkeleton(skeleton, locale).format(Date(time))
}
