//
//  TableWidget.swift
//  Omnigram Widgets
//
//  Messenger: Die Spielrunden: am eigenen Tisch, wer dran ist, was die
//  Spielleitung tut und wie es den Helden geht, in fremden Gruppen, was dort
//  zuletzt geschah (TableRounds.swift).
//

import AppIntents
import SwiftUI
import WidgetKit

struct TableWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "Table",
            intent: TableConfiguration.self,
            provider: HomeWidgetConfiguredProvider(
                followUps: { snapshot, now in
                    // Danach ist der Spielabend vorbei, auch ohne neue Daten.
                    snapshot.eveningEnds(after: now).map { [$0.addingTimeInterval(1)] } ?? []
                },
                refreshing: .table
            ) { _, _, _ in [] }
        ) { entry in
            HomeWidgetFrame(entry: entry.base) { snapshot in
                TableContent(
                    choice: snapshot.tables(entry.configuration.table?.id, now: entry.date),
                    snapshot: snapshot, now: entry.date
                )
            }
        }
        .configurationDisplayName("Game Table")
        .description("What is happening in your games and whose turn it is.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct TableConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Game Table"
    static let description = IntentDescription("Choose which game the widget shows.")

    @Parameter(title: "Game") var table: TableEntity?
}

extension HomeWidgetSnapshot.Table.Activity {
    var symbol: String {
        switch self {
        case .paused: "pause.circle.fill"
        case .turn: "hand.point.right.fill"
        case .busy: "ellipsis.bubble.fill"
        }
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
    let choice: HomeWidgetSnapshot.TableSelection
    let snapshot: HomeWidgetSnapshot
    let now: Date

    @Environment(\.widgetFamily) private var family

    /// Mehrere Runden, und Platz für alle.
    private var overview: [HomeWidgetSnapshot.Table]? {
        guard family == .systemMedium || family == .systemLarge, case .all(let tables) = choice
        else { return nil }
        return tables
    }

    private var isGone: Bool {
        if case .gone = choice { true } else { false }
    }

    var body: some View {
        let strings = snapshot.strings
        Group {
            if snapshot.privacy == .counts {
                HomeWidgetHidden(strings: strings)
            } else if let overview {
                TableOverview(tables: overview, strings: strings, now: now)
            } else if let table = choice.newest {
                switch family {
                case .accessoryRectangular:
                    TableAccessory(table: table, strings: strings)
                case .systemSmall:
                    TableSmall(table: table, strings: strings, now: now)
                default:
                    if table.kind == .stage {
                        TableBoard(table: table, strings: strings, now: now)
                    } else {
                        TableChat(table: table, strings: strings, now: now)
                    }
                }
            } else {
                HomeWidgetMessage(
                    text: Text(strings[isGone ? .gone : .noTable]), systemImage: "dice"
                )
            }
        }
        .widgetURL((overview == nil ? choice.newest?.url : nil) ?? HomeWidgetLink.chats)
    }
}

private struct TableBoard: View {
    let table: HomeWidgetSnapshot.Table
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                HomeWidgetHeader(title: table.title, isPrivate: true)
                // Die letzte Nachricht am Tisch: Der Abend kann vorbei sein.
                HomeWidgetSizedTime(time: Date(milliseconds: table.updatedAt), now: now)
            }
            ForEach(
                table.activities(strings).prefix(family == .systemLarge ? 2 : 1), id: \.self
            ) {
                TableActivity(activity: $0, line: $0.line(strings))
            }
            TableHeroes(table: table)
        }
    }
}

struct TableHeroes: View {
    let table: HomeWidgetSnapshot.Table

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
        HomeWidgetRows(items: places, url: { _ in table.url }) { place in
            TableHero(hero: place.hero, isBorder: place.isBorder)
        }
    }
}

/// Wer dran ist, hervorgehoben; Pause und Spielleitung schlicht. Auch in der
/// Live Activity.
struct TableActivity: View {
    let activity: HomeWidgetSnapshot.Table.Activity
    /// `activity.line`, dort schon fertig im Zustand.
    let line: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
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
                if family == .systemMedium {
                    TableConditions(conditions: hero.conditions)
                }
                Spacer(minLength: 0)
                ForEach(hero.values(first: valueCount), id: \.label) {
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

    private var valueCount: Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 2
        default: 3
        }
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

struct TableValue: View {
    let value: HomeWidgetSnapshot.Table.Value

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            if value.low {
                Image(systemName: "exclamationmark.triangle.fill")
            }
            // Ist es zu eng, fällt die Bezeichnung weg, nie die Zahl.
            ViewThatFits(in: .horizontal) {
                Text(verbatim: "\(value.label) \(value.value)")
                Text(verbatim: value.value)
            }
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
        let headline = table.headline(strings)
        let party = table.heroes.filter { !$0.foe }
        // Wem es schlecht geht, zuerst: Für alle ist kein Platz.
        let heroes = (party.filter(\.isLow) + party.filter { !$0.isLow }).prefix(2)
        let question = headline == .offer ? table.line : nil
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(table.title)
                    .font(.caption)
                    .widgetAccentable()
                if table.kind == .chat {
                    Spacer(minLength: 0)
                    HomeWidgetBadge(count: table.unread)
                }
            }
            if let headline {
                Text(headline.text(strings))
                    .font(.headline)
                    .lineLimit(heroes.isEmpty && question == nil ? 2 : 1)
            }
            if let question {
                Text(question)
                    .font(.footnote)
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
            names: [table.title, headline?.text(strings), question] + heroes.flatMap(\.spoken),
            details: table.spokenUnread(strings)
        )
    }
}
