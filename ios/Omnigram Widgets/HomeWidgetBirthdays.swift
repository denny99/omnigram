//
//  HomeWidgetBirthdays.swift
//  Omnigram Widgets
//
//  Messenger: Wann der nächste Geburtstag ist. Der Snapshot kann Tage alt
//  sein, deshalb zählen hier nur Tag und Monat.
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher nur
//  Foundation.
//

import Foundation

struct HomeWidgetNextBirthday {
    let birthday: HomeWidgetSnapshot.Birthday
    let date: Date
    /// 0 = heute.
    let days: Int
    /// `nil`, wenn das Jahr unbekannt ist.
    let age: Int?

    init?(_ birthday: HomeWidgetSnapshot.Birthday, now: Date, calendar: Calendar) {
        let today = calendar.startOfDay(for: now)
        let year = calendar.component(.year, from: today)
        guard
            let date = [year, year + 1].lazy
                .compactMap({ Self.date(of: birthday, in: $0, calendar: calendar) })
                .first(where: { $0 >= today }),
            let days = calendar.dateComponents([.day], from: today, to: date).day
        else { return nil }
        self.birthday = birthday
        self.date = date
        self.days = days
        age = birthday.year
            .map { calendar.component(.year, from: date) - $0 }
            .flatMap { $0 > 0 ? $0 : nil }
    }

    /// Der 29. Februar fällt ohne Schaltjahr auf den 28.
    private static func date(
        of birthday: HomeWidgetSnapshot.Birthday, in year: Int, calendar: Calendar
    ) -> Date? {
        guard
            1...12 ~= birthday.month,
            let month = calendar.date(from: DateComponents(year: year, month: birthday.month)),
            let length = calendar.range(of: .day, in: .month, for: month)?.count,
            birthday.day >= 1,
            let day = calendar.date(
                byAdding: .day, value: min(birthday.day, length) - 1, to: month
            )
        else { return nil }
        return calendar.startOfDay(for: day)
    }

    /// „heute“, „morgen“, „in 3 Tagen“.
    func relativeDay(_ locale: Locale) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = .named
        return formatter.localizedString(from: DateComponents(day: days))
    }

    /// „in 3 Tagen · wird 36“
    func summary(_ strings: HomeWidgetStrings, locale: Locale) -> String {
        var parts = [relativeDay(locale)]
        if let age {
            parts.append(
                strings[.turnsAge].replacingOccurrences(
                    of: "{age}", with: age.formatted(.number.locale(locale))
                )
            )
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension HomeWidgetSnapshot {
    /// Nächste zuerst, bei gleichem Tag in der Reihenfolge der App.
    func nextBirthdays(at now: Date, calendar: Calendar = .homeWidget) -> [HomeWidgetNextBirthday] {
        birthdays
            .compactMap { HomeWidgetNextBirthday($0, now: now, calendar: calendar) }
            .enumerated()
            .sorted { ($0.element.days, $0.offset) < ($1.element.days, $1.offset) }
            .map(\.element)
    }
}

extension Calendar {
    /// Geburtstage stehen gregorianisch im Snapshot, gleich welchen Kalender
    /// das Gerät benutzt.
    static var homeWidget: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    func nextMidnight(after date: Date) -> Date {
        let today = startOfDay(for: date)
        return self.date(byAdding: .day, value: 1, to: today).map(startOfDay)
            ?? today.addingTimeInterval(24 * 60 * 60)
    }
}
