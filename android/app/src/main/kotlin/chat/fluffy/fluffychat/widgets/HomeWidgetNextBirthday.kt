package chat.fluffy.fluffychat.widgets

import java.time.LocalDate
import java.time.YearMonth
import java.time.temporal.ChronoUnit

/**
 * Der nächste Geburtstag, von heute aus gerechnet: Der Snapshot kann Tage alt
 * sein, seine Reihenfolge stimmt dann nicht mehr.
 */
data class HomeWidgetNextBirthday(
    val birthday: HomeWidgetBirthday,
    val date: LocalDate,
    /** 0: heute. */
    val days: Int,
    /** null ohne Geburtsjahr. */
    val age: Int?,
) {
    companion object {
        /** Nächste zuerst; bei gleichem Tag bleibt die Reihenfolge des Snapshots. */
        fun all(birthdays: List<HomeWidgetBirthday>, today: LocalDate) =
            birthdays.mapNotNull { of(it, today) }.sortedBy { it.days }

        fun of(birthday: HomeWidgetBirthday, today: LocalDate): HomeWidgetNextBirthday? {
            val thisYear = dateIn(today.year, birthday) ?: return null
            val date = if (thisYear < today) dateIn(today.year + 1, birthday)!! else thisYear
            return HomeWidgetNextBirthday(
                birthday = birthday,
                date = date,
                days = ChronoUnit.DAYS.between(today, date).toInt(),
                age = birthday.year?.let { date.year - it }?.takeIf { it > 0 },
            )
        }

        /** Der 29. Februar fällt ohne Schaltjahr auf den 28. */
        private fun dateIn(year: Int, birthday: HomeWidgetBirthday): LocalDate? {
            if (birthday.month !in 1..12 || birthday.day !in 1..31) return null
            val month = YearMonth.of(year, birthday.month)
            return month.atDay(minOf(birthday.day, month.lengthOfMonth()))
        }
    }
}
