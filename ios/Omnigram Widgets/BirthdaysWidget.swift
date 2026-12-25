//
//  BirthdaysWidget.swift
//  Omnigram Widgets
//
//  Messenger: Die nächsten Geburtstage, auf kleinem Platz nur der nächste Tag.
//

import SwiftUI
import WidgetKit

struct BirthdaysWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "Birthdays",
            // Um Mitternacht wird aus „morgen“ „heute“, auch wenn das System
            // dann gerade nicht nachlädt.
            provider: HomeWidgetProvider(followUps: { [Calendar.homeWidget.nextMidnight(after: $0)] }) {
                snapshot, _ in
                // Alle: Nach Mitternacht sind andere vorn.
                snapshot.birthdays.compactMap(\.avatar.source)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                BirthdaysContent(
                    birthdays: snapshot.nextBirthdays(at: entry.date), snapshot: snapshot,
                    images: entry.images
                )
            }
        }
        .configurationDisplayName("Birthdays")
        .description("Whose birthday is next.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

extension HomeWidgetNextBirthday: Identifiable {
    var id: URL { birthday.url }
}

private struct BirthdaysContent: View {
    let birthdays: [HomeWidgetNextBirthday]
    let snapshot: HomeWidgetSnapshot
    let images: HomeWidgetImages

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let strings = snapshot.strings
        Group {
            if snapshot.privacy == .counts {
                HomeWidgetHidden(strings: strings)
            } else if birthdays.isEmpty {
                HomeWidgetMessage(
                    text: Text(strings[.noBirthdays]), systemImage: "birthday.cake"
                )
            } else {
                switch family {
                case .accessoryRectangular:
                    BirthdayAccessory(day: BirthdayDay(birthdays), strings: strings)
                case .systemSmall:
                    BirthdayLarge(day: BirthdayDay(birthdays), strings: strings, images: images)
                default:
                    VStack(alignment: .leading, spacing: 4) {
                        HomeWidgetHeader(title: strings[.birthdays])
                        HomeWidgetRows(items: Array(birthdays.prefix(3)), url: \.birthday.url) {
                            BirthdayRow(birthday: $0, strings: strings, images: images)
                        }
                    }
                }
            }
        }
        .widgetURL(
            (family == .systemMedium ? nil : birthdays.first?.birthday.url) ?? HomeWidgetLink.chats
        )
    }
}

/// Alle, die am nächsten Tag feiern: Wo nur einer hinpasst, fehlte sonst der
/// zweite.
private struct BirthdayDay {
    let first: HomeWidgetNextBirthday
    let names: [String]

    init(_ birthdays: [HomeWidgetNextBirthday]) {
        first = birthdays[0]
        names = birthdays.filter { $0.days == birthdays[0].days }.map(\.birthday.title)
    }

    var isToday: Bool { first.days == 0 }

    func title(_ locale: Locale) -> String {
        names.formatted(.list(type: .and, width: .short).locale(locale))
    }

    /// Das Alter nur, wenn klar ist, wessen.
    func summary(_ strings: HomeWidgetStrings, _ locale: Locale) -> String {
        names.count == 1 ? first.summary(strings, locale: locale) : first.relativeDay(locale)
    }
}

/// Der Tag in Worten, heute hervorgehoben.
private struct BirthdaySummary: View {
    let text: String
    let isToday: Bool

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            if isToday {
                Image(systemName: "birthday.cake.fill")
            }
            Text(text)
        }
        .font(.footnote)
        .fontWeight(isToday ? .semibold : .regular)
        .foregroundStyle(
            isToday
                ? theme.onFill(theme.color(.onPrimaryContainer)) : theme.color(.onSurfaceVariant)
        )
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, isToday ? 8 : 0)
        .padding(.vertical, isToday ? 2 : 0)
        .background(isToday ? theme.fill(theme.color(.primaryContainer)) : .clear, in: Capsule())
        .widgetAccentable(isToday)
    }
}

private struct BirthdayLarge: View {
    let day: BirthdayDay
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages

    @Environment(\.locale) private var locale

    var body: some View {
        let avatar = day.first.birthday.avatar
        let title = day.title(locale)
        let summary = day.summary(strings, locale)
        VStack(alignment: .leading, spacing: 4) {
            HomeWidgetHeader(title: strings[.birthdays])
            // Bei großer Schrift und zwei Zeilen Namen wird das Bild kleiner.
            ViewThatFits(in: .vertical) {
                ForEach([44, 24], id: \.self) { size in
                    VStack(alignment: .leading, spacing: 4) {
                        HomeWidgetAvatar(avatar: avatar, image: images[avatar.source], size: size)
                        Text(title)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .lineLimit(day.names.count > 1 ? 2 : 1)
                            .minimumScaleFactor(0.8)
                            .privacySensitive()
                        BirthdaySummary(text: summary, isToday: day.isToday)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        }
        .homeWidgetAccessibility(names: [title], details: [strings[.birthdays], summary])
    }
}

private struct BirthdayRow: View {
    let birthday: HomeWidgetNextBirthday
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let person = birthday.birthday
        let summary = birthday.summary(strings, locale: locale)
        HStack(spacing: 10) {
            HomeWidgetAvatar(avatar: person.avatar, image: images[person.avatar.source], size: 32)
            VStack(alignment: .leading, spacing: 1) {
                HomeWidgetTitle(title: person.title, isUnread: birthday.days == 0)
                BirthdaySummary(text: summary, isToday: birthday.days == 0)
            }
            Spacer(minLength: 0)
            Text(birthday.date, format: .dateTime.day().month(.abbreviated))
                .font(.caption2)
                .foregroundStyle(theme.color(.onSurfaceVariant))
                .fixedSize()
        }
        .homeWidgetAccessibility(
            names: [person.title], details: [summary],
            value: Text(birthday.date, format: .dateTime.day().month(.wide))
        )
    }
}

private struct BirthdayAccessory: View {
    let day: BirthdayDay
    let strings: HomeWidgetStrings

    @Environment(\.locale) private var locale

    var body: some View {
        let title = day.title(locale)
        let summary = day.summary(strings, locale)
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: day.isToday ? "birthday.cake.fill" : "birthday.cake")
                Text(strings[.birthdays])
            }
            .font(.caption)
            .widgetAccentable()
            Text(title)
                .font(.headline)
                .privacySensitive()
            Text(summary)
                .foregroundStyle(day.isToday ? .primary : .secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .homeWidgetAccessibility(names: [title], details: [strings[.birthdays], summary])
    }
}
