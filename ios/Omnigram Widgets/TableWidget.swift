//
//  TableWidget.swift
//  Omnigram Widgets
//
//  Messenger: Der Spieltisch: wer dran ist, was die Spielleitung tut und wie es
//  den Helden geht.
//

import SwiftUI
import WidgetKit

struct TableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "Table",
            provider: HomeWidgetProvider(refreshing: .table) { _, _ in [] }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                TableContent(snapshot: snapshot, now: entry.date)
            }
        }
        .configurationDisplayName("Game Table")
        .description("Whose turn it is and how the heroes are doing.")
        .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
    }
}

extension HomeWidgetSnapshot.Table.Activity {
    fileprivate var symbol: String {
        switch self {
        case .paused: "pause.circle.fill"
        case .turn: "hand.point.right.fill"
        case .busy: "ellipsis.bubble.fill"
        }
    }

    /// „Brór ist dran · Wahrnehmung“
    fileprivate func line(_ strings: HomeWidgetStrings) -> String {
        if case .turn(_, let ask?) = self { "\(text(strings)) · \(ask)" } else { text(strings) }
    }

    fileprivate var isTurn: Bool {
        if case .turn = self { true } else { false }
    }
}

extension HomeWidgetSnapshot.Table.Hero {
    /// Niedriges Leben darf nicht hinter anderen Werten verschwinden.
    fileprivate func values(first count: Int) -> [HomeWidgetSnapshot.Table.Value] {
        Array((values.filter(\.low) + values.filter { !$0.low }).prefix(count))
    }

    /// Was VoiceOver zu einem Helden sagt, mit dem, was man sonst nur an Farbe
    /// und Symbol sieht.
    fileprivate var spoken: [String?] {
        [
            name, foe ? String(localized: "Opponent") : nil,
            isLow ? String(localized: "Low health") : nil,
        ] + values.map { "\($0.label) \($0.value)" } + conditions
    }
}

private struct TableContent: View {
    let snapshot: HomeWidgetSnapshot
    let now: Date

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let strings = snapshot.strings
        Group {
            if snapshot.privacy == .counts {
                HomeWidgetHidden(strings: strings)
            } else if let table = snapshot.table {
                if family == .accessoryRectangular {
                    TableAccessory(table: table, strings: strings)
                } else {
                    TableBoard(table: table, strings: strings, now: now)
                }
            } else {
                HomeWidgetMessage(text: Text(strings[.noTable]), systemImage: "dice")
            }
        }
        .widgetURL(snapshot.table?.url ?? HomeWidgetLink.chats)
    }
}

private struct TableBoard: View {
    let table: HomeWidgetSnapshot.Table
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.widgetFamily) private var family

    private struct Place: Identifiable {
        let id: Int
        let hero: HomeWidgetSnapshot.Table.Hero
        /// Hier beginnen die Gegner.
        let isBorder: Bool
    }

    var body: some View {
        let firstFoe = table.heroes.firstIndex(where: \.foe)
        let places = table.heroes.enumerated().map { index, hero in
            Place(id: index, hero: hero, isBorder: index > 0 && index == firstFoe)
        }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                HomeWidgetHeader(title: table.title, isPrivate: true)
                // Die letzte Nachricht am Tisch: Der Abend kann vorbei sein.
                HomeWidgetSizedTime(time: Date(milliseconds: table.updatedAt), now: now)
            }
            ForEach(
                table.activities(strings).prefix(family == .systemLarge ? 2 : 1), id: \.self
            ) {
                TableActivity(activity: $0, strings: strings)
            }
            HomeWidgetRows(items: places, url: { _ in table.url }) { place in
                TableHero(hero: place.hero, isBorder: place.isBorder)
            }
        }
    }
}

/// Wer dran ist, hervorgehoben; Pause und Spielleitung schlicht.
private struct TableActivity: View {
    let activity: HomeWidgetSnapshot.Table.Activity
    let strings: HomeWidgetStrings

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        let line = activity.line(strings)
        HStack(spacing: 6) {
            Image(systemName: activity.symbol)
            Text(line)
                .privacySensitive(activity.isTurn)
        }
        .font(.subheadline)
        .fontWeight(activity.isTurn ? .semibold : .regular)
        .foregroundStyle(color)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, activity.isTurn ? 8 : 0)
        .padding(.vertical, activity.isTurn ? 3 : 0)
        .background(
            activity.isTurn ? theme.fill(theme.color(.primaryContainer)) : .clear, in: Capsule()
        )
        .widgetAccentable(activity.isTurn)
        .homeWidgetAccessibility(
            names: activity.isTurn ? [line] : [], details: activity.isTurn ? [] : [line]
        )
    }

    private var color: Color {
        switch activity {
        case .paused: theme.color(.warning)
        case .turn: theme.onFill(theme.color(.onPrimaryContainer))
        case .busy: theme.color(.onSurfaceVariant)
        }
    }
}

private struct TableHero: View {
    let hero: HomeWidgetSnapshot.Table.Hero
    let isBorder: Bool

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let isLarge = family == .systemLarge
        VStack(alignment: .leading, spacing: 3) {
            if isBorder {
                Rectangle()
                    .fill(theme.color(.outlineVariant))
                    .frame(height: 1)
            }
            HStack(spacing: 6) {
                if hero.foe {
                    Image(systemName: "figure.fencing")
                        .font(.caption)
                }
                Text(hero.name)
                    .font(.subheadline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .privacySensitive()
                    .layoutPriority(1)
                if !isLarge {
                    TableConditions(conditions: hero.conditions)
                }
                Spacer(minLength: 0)
                ForEach(hero.values(first: isLarge ? 3 : 2), id: \.label) {
                    TableValue(value: $0)
                }
                .layoutPriority(2)
            }
            // Ausdrücklich, sonst färbt `Link` den Namen wie einen Link.
            .foregroundStyle(theme.color(hero.foe ? .onSurfaceVariant : .onSurface))
            if isLarge {
                TableConditions(conditions: hero.conditions)
            }
        }
        .homeWidgetAccessibility(names: hero.spoken, details: [])
    }
}

private struct TableConditions: View {
    let conditions: [String]

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        if !conditions.isEmpty {
            Text(conditions.formatted(.list(type: .and, width: .narrow).locale(locale)))
                .font(.caption)
                .foregroundStyle(theme.color(.onSurfaceVariant))
                .lineLimit(1)
                .privacySensitive()
        }
    }
}

private struct TableValue: View {
    let value: HomeWidgetSnapshot.Table.Value

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            if value.low {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            Text(verbatim: "\(value.label) \(value.value)")
                .monospacedDigit()
        }
        .font(.caption)
        .fontWeight(value.low ? .bold : .medium)
        .foregroundStyle(value.low ? theme.onFill(theme.color(.onError)) : theme.color(.onSurface))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, value.low ? 6 : 0)
        .padding(.vertical, value.low ? 1 : 0)
        .background(value.low ? theme.fill(theme.color(.error)) : .clear, in: Capsule())
        .widgetAccentable(value.low)
        .privacySensitive()
    }
}

private struct TableAccessory: View {
    let table: HomeWidgetSnapshot.Table
    let strings: HomeWidgetStrings

    var body: some View {
        let activity = table.activities(strings).first?.line(strings)
        let party = table.heroes.filter { !$0.foe }
        // Wem es schlecht geht, zuerst: Für alle ist kein Platz.
        let heroes = (party.filter(\.isLow) + party.filter { !$0.isLow }).prefix(2)
        VStack(alignment: .leading, spacing: 1) {
            Text(table.title)
                .font(.caption)
                .widgetAccentable()
            if let activity {
                Text(activity)
                    .font(.headline)
            }
            HStack(spacing: 6) {
                ForEach(heroes, id: \.name) { hero in
                    HStack(spacing: 2) {
                        if hero.isLow {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                        }
                        Text(verbatim: "\(hero.name) \(hero.values(first: 1).first?.value ?? "")")
                    }
                }
            }
            .font(.footnote)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .privacySensitive()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .homeWidgetAccessibility(
            names: [table.title, activity] + heroes.flatMap(\.spoken), details: []
        )
    }
}
