//
//  TableRounds.swift
//  Omnigram Widgets
//
//  Messenger: Die Übersicht aller Spielrunden, eine Runde in einer fremden
//  Gruppe und das kleine Widget.
//

import SwiftUI
import WidgetKit

extension HomeWidgetSnapshot.Table {
    fileprivate var date: Date { Date(milliseconds: updatedAt) }

    /// Der Zähler in Worten.
    func spokenUnread(_ strings: HomeWidgetStrings) -> [String] {
        unread > 0 ? ["\(strings[.unread]): \(unread)"] : []
    }
}

// MARK: - Alle Runden

struct TableOverview: View {
    let tables: [HomeWidgetSnapshot.Table]
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let size: TableRow.Size = if family == .systemLarge {
            tables.count <= 4 ? .large : .normal
        } else {
            tables.count <= 2 ? .normal : .compact
        }
        VStack(alignment: .leading, spacing: size == .compact ? 0 : 4) {
            HomeWidgetHeader(title: strings[.tables])
            HomeWidgetRows(items: tables, url: \.url) { table in
                TableRow(table: table, strings: strings, size: size, now: now)
            }
        }
    }
}

private struct TableRow: View {
    enum Size {
        /// So passen drei Runden in das mittlere Widget.
        case compact
        case normal
        /// Mehrere Zeilen Text.
        case large
    }

    let table: HomeWidgetSnapshot.Table
    let strings: HomeWidgetStrings
    let size: Size
    let now: Date

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        let headline = table.headline(strings)
        let isLong = size == .large
        let font = size == .compact ? Font.caption : .footnote
        // Unter dem Angebot die Frage dazu.
        let text = headline == .offer
            ? (isLong ? table.line : nil)
            : headline?.text(strings) ?? (table.unread > 0 ? strings[.noPreview] : nil)
        HStack(alignment: isLong ? .top : .center, spacing: 10) {
            TableSymbol(headline: headline, size: size == .compact ? 28 : 36)
            VStack(alignment: .leading, spacing: size == .compact ? 0 : 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    HomeWidgetTitle(
                        title: table.title, isUnread: table.unread > 0,
                        font: size == .compact ? .footnote : .subheadline
                    )
                    Spacer(minLength: 0)
                    HomeWidgetSizedTime(time: table.date, now: now)
                }
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        if headline == .offer {
                            Text(strings[.offer])
                                .font(font)
                                .fontWeight(.semibold)
                                .foregroundStyle(theme.color(.primary))
                                .lineLimit(1)
                                .widgetAccentable()
                        }
                        HomeWidgetPreview(text: text, lineLimit: isLong ? 3 : 1, font: font)
                    }
                    Spacer(minLength: 0)
                    HomeWidgetBadge(count: table.unread)
                        // Sonst macht die Kapsel ihre Zeile höher als der Text.
                        .padding(.vertical, size == .compact ? -1 : 0)
                }
            }
        }
        .padding(.vertical, isLong ? 3 : 0)
        .homeWidgetAccessibility(
            names: [table.title, text],
            details: (headline == .offer ? [strings[.offer]] : []) + table.spokenUnread(strings),
            value: HomeWidgetTime.text(table.date, now: now)
        )
    }
}

/// Steht, wo in der Chatliste das Bild steht. Ein wartendes Angebot fällt auf.
private struct TableSymbol: View {
    let headline: HomeWidgetSnapshot.Table.Headline?
    let size: CGFloat

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        let isOffer = headline == .offer
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(
                theme.onFill(theme.color(isOffer ? .onPrimary : .onPrimaryContainer))
            )
            .widgetAccentable()
            .frame(width: size, height: size)
            .background(
                theme.fill(theme.color(isOffer ? .primary : .primaryContainer)), in: Circle()
            )
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch headline {
        case .offer: TableOffer.symbol
        case .activity(let activity): activity.symbol
        default: "dice.fill"
        }
    }
}

// MARK: - Eine Runde in einer fremden Gruppe

struct TableChat: View {
    let table: HomeWidgetSnapshot.Table
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let isLarge = family == .systemLarge
        let options = isLarge ? table.offer?.options ?? [] : []
        let font = !isLarge ? Font.body : options.isEmpty ? .title2 : .title3
        VStack(alignment: .leading, spacing: isLarge ? 8 : 4) {
            HStack(spacing: 6) {
                HomeWidgetHeader(
                    title: table.title, unread: table.unread, unreadLabel: strings[.unread],
                    isPrivate: true
                )
                HomeWidgetSizedTime(time: table.date, now: now)
            }
            if let scene = table.scene {
                TableScene(title: scene)
            }
            if let line = table.line {
                TableLine(text: line, font: font)
            }
            if table.offer != nil {
                TableOffer(text: strings[.offer])
            }
            if !options.isEmpty {
                TableOptions(options: options)
                    // Die Frage gibt nach, nicht die Antworten.
                    .layoutPriority(1)
            }
            if table.headline(strings) == nil {
                TableQuiet(isUnread: table.unread > 0, strings: strings)
            }
        }
    }
}

/// „Ihr habt die Wahl“
private struct TableOffer: View {
    static let symbol = "arrow.triangle.branch"

    let text: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        // Klein ist der Satz wichtiger als das Symbol.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Image(systemName: Self.symbol)
                Text(text)
            }
            .font(.subheadline)
            Text(text)
                .font(.footnote)
                .minimumScaleFactor(0.7)
        }
        .fontWeight(.semibold)
        .foregroundStyle(theme.onFill(theme.color(.onPrimary)))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(theme.fill(theme.color(.primary)), in: Capsule())
        .widgetAccentable()
        .homeWidgetAccessibility(names: [], details: [text])
    }
}

/// Alle Möglichkeiten, lange auf zwei Zeilen; ist es dafür zu eng, auf einer,
/// und erst dann fehlen die letzten.
private struct TableOptions: View {
    let options: [String]

    private struct Attempt: Hashable {
        let count: Int
        let lines: Int
    }

    var body: some View {
        let attempts = [Attempt(count: options.count, lines: 2)]
            + (1...max(options.count, 1)).reversed().map { Attempt(count: $0, lines: 1) }
        ViewThatFits(in: .vertical) {
            ForEach(attempts, id: \.self) { attempt in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(options.prefix(attempt.count).indices, id: \.self) { index in
                        TableOption(number: index + 1, text: options[index], lines: attempt.lines)
                    }
                }
            }
        }
    }
}

private struct TableOption: View {
    let number: Int
    let text: String
    let lines: Int

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number, format: .number)
                .fontWeight(.bold)
                .monospacedDigit()
                .foregroundStyle(theme.color(.primary))
                .widgetAccentable()
            Text(text)
                .foregroundStyle(theme.color(.onSurface))
                .lineLimit(lines)
                .privacySensitive()
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .homeWidgetAccessibility(names: ["\(number)", text], details: [])
    }
}

private struct TableScene: View {
    let title: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "photo")
            Text(title)
                .privacySensitive()
        }
        .font(.caption)
        .foregroundStyle(theme.color(.onSurfaceVariant))
        .lineLimit(1)
        .homeWidgetAccessibility(names: [title], details: [])
    }
}

/// Was die Spielleitung zuletzt schrieb, so viel davon, wie hineinpasst.
private struct TableLine: View {
    let text: String
    let font: Font

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(theme.color(.onSurface))
            .minimumScaleFactor(0.8)
            .privacySensitive()
            .homeWidgetAccessibility(names: [text], details: [])
    }
}

/// Es gibt keinen Text, oder er darf nicht gezeigt werden.
private struct TableQuiet: View {
    let isUnread: Bool
    let strings: HomeWidgetStrings

    var body: some View {
        HomeWidgetMessage(
            text: Text(strings[isUnread ? .noPreview : .allRead]),
            systemImage: isUnread ? "bubble.left" : "checkmark.circle"
        )
    }
}

// MARK: - Klein

struct TableSmall: View {
    let table: HomeWidgetSnapshot.Table
    let strings: HomeWidgetStrings
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HomeWidgetHeader(title: table.title, isPrivate: true)
            switch table.headline(strings) {
            case .offer:
                TableOffer(text: strings[.offer])
                if let line = table.line { TableLine(text: line, font: .footnote) }
            case .activity(let activity):
                // Eng fällt weg, was verlangt wird, nicht wer dran ist.
                ViewThatFits(in: .horizontal) {
                    TableActivity(activity: activity, line: activity.line(strings))
                    TableActivity(activity: activity, line: activity.text(strings))
                }
            case .line(let text), .scene(let text):
                TableLine(text: text, font: .subheadline)
            case nil:
                if table.heroes.isEmpty {
                    TableQuiet(isUnread: table.unread > 0, strings: strings)
                }
            }
            if table.heroes.isEmpty {
                Spacer(minLength: 0)
            } else {
                TableHeroes(table: table)
            }
            HStack(spacing: 4) {
                HomeWidgetTime(time: table.date, now: now)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                HomeWidgetBadge(count: table.unread)
                    .homeWidgetAccessibility(names: [], details: table.spokenUnread(strings))
            }
        }
    }
}
