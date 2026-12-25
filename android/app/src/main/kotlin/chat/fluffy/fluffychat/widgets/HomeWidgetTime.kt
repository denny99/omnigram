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

/** Wie lange etwas her ist. Unter einem Tag nach Stunden, danach nach Kalendertagen. */
internal data class HomeWidgetAge(val unit: Unit, val count: Int = 0) {
    enum class Unit { NOW, MINUTES, HOURS, YESTERDAY, DAYS, DATE, DATE_WITH_YEAR }

    companion object {
        fun of(time: Long, now: Long, zone: ZoneId = ZoneId.systemDefault()): HomeWidgetAge {
            val minutes = ChronoUnit.MINUTES.between(
                Instant.ofEpochMilli(time), Instant.ofEpochMilli(now),
            )
            // Auch „in der Zukunft“, wenn die Uhren nicht ganz gleich gehen.
            if (minutes < 1) return HomeWidgetAge(Unit.NOW)
            if (minutes < 60) return HomeWidgetAge(Unit.MINUTES, minutes.toInt())
            if (minutes < 24 * 60) return HomeWidgetAge(Unit.HOURS, (minutes / 60).toInt())
            val day = Instant.ofEpochMilli(time).atZone(zone).toLocalDate()
            val today = Instant.ofEpochMilli(now).atZone(zone).toLocalDate()
            val days = ChronoUnit.DAYS.between(day, today)
            return when {
                days <= 1 -> HomeWidgetAge(Unit.YESTERDAY)
                days < 7 -> HomeWidgetAge(Unit.DAYS, days.toInt())
                day.year == today.year -> HomeWidgetAge(Unit.DATE)
                else -> HomeWidgetAge(Unit.DATE_WITH_YEAR)
            }
        }
    }
}

/**
 * „vor 5 Min.“ in der Sprache der App. Nicht mit DateUtils, das kennt nur die
 * Sprache des Systems.
 */
class HomeWidgetTime(snapshot: HomeWidgetSnapshot) {
    private val locale = snapshot.locale
        ?.let { ULocale.forLanguageTag(it.replace('_', '-')) }
        ?: ULocale.forLocale(Locale.getDefault())
    private val relative = RelativeDateTimeFormatter.getInstance(
        locale, null, RelativeDateTimeFormatter.Style.SHORT, DisplayContext.CAPITALIZATION_NONE,
    )

    fun ago(time: Long, now: Long = System.currentTimeMillis()): String {
        val age = HomeWidgetAge.of(time, now)
        return when (age.unit) {
            HomeWidgetAge.Unit.NOW -> relative.format(Direction.PLAIN, AbsoluteUnit.NOW)
            HomeWidgetAge.Unit.MINUTES -> last(age, RelativeUnit.MINUTES)
            HomeWidgetAge.Unit.HOURS -> last(age, RelativeUnit.HOURS)
            HomeWidgetAge.Unit.YESTERDAY -> relative.format(Direction.LAST, AbsoluteUnit.DAY)
            HomeWidgetAge.Unit.DAYS -> last(age, RelativeUnit.DAYS)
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

    private fun last(age: HomeWidgetAge, unit: RelativeUnit) =
        relative.format(age.count.toDouble(), Direction.LAST, unit)

    private fun date(time: Long, skeleton: String) =
        DateFormat.getInstanceForSkeleton(skeleton, locale).format(Date(time))
}
