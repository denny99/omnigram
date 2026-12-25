//
//  HomeWidgetRow.swift
//  Omnigram Widgets
//
//  Messenger: Eine Zeile der Chatliste und ihre Teile: Name, Vorschau, Zeit
//  und Zähler. Dazu die Liste, die so viele Zeilen zeigt, wie hineinpassen.
//

import SwiftUI
import WidgetKit

/// So viele Zeilen, wie bei der eingestellten Schriftgröße ganz hineinpassen,
/// jede mit eigenem Ziel (nicht in `systemSmall`).
struct HomeWidgetRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let url: (Item) -> URL
    @ViewBuilder let row: (Item) -> Row

    /// Lieber eine Zeile mehr als Luft dazwischen.
    private struct Attempt: Hashable {
        let count: Int
        let padding: CGFloat
    }

    var body: some View {
        let attempts = (1...max(items.count, 1)).reversed().flatMap { count in
            [Attempt(count: count, padding: 3), Attempt(count: count, padding: 0)]
        }
        ViewThatFits(in: .vertical) {
            ForEach(attempts, id: \.self) { attempt in
                let isTight = attempt.count < items.count || attempt.padding == 0
                VStack(spacing: 0) {
                    ForEach(items.prefix(attempt.count)) { item in
                        HomeWidgetTileLink(url: url(item)) {
                            row(item)
                                .padding(.vertical, attempt.padding)
                                // Ist die Liste abgeschnitten oder eng, füllen
                                // die Zeilen den Rest der Höhe.
                                .frame(maxHeight: isTight ? .infinity : nil)
                                .contentShape(Rectangle())
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct HomeWidgetRow: View {
    let row: HomeWidgetSnapshot.Row
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            HomeWidgetAvatar(
                avatar: row.avatar, image: images[row.avatar.source],
                logo: images[row.logoSource], size: 36
            )
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    HomeWidgetTitle(title: row.title, isUnread: row.unread > 0)
                    Spacer(minLength: 0)
                    HomeWidgetSizedTime(time: row.date, now: now)
                }
                HStack(spacing: 6) {
                    HomeWidgetPreview(text: row.shownPreview(strings))
                    Spacer(minLength: 0)
                    HomeWidgetBadge(row)
                }
            }
        }
        .homeWidgetAccessibility(row, strings: strings, now: now)
    }
}

struct HomeWidgetTitle: View {
    let title: String
    let isUnread: Bool
    var font = Font.subheadline

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Text(title)
            .font(font)
            .fontWeight(isUnread ? .semibold : .regular)
            // Ausdrücklich, sonst färbt `Link` den Namen wie einen Link.
            .foregroundStyle(theme.color(.onSurface))
            .lineLimit(1)
            .privacySensitive()
    }
}

struct HomeWidgetPreview: View {
    let text: String?
    var lineLimit = 1
    var font = Font.footnote

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        if let text {
            Text(text)
                .font(font)
                .foregroundStyle(theme.color(.onSurfaceVariant))
                .lineLimit(lineLimit)
                // `Link` setzt mehrere Zeilen sonst mittig.
                .multilineTextAlignment(.leading)
                .privacySensitive()
        }
    }
}

/// Zeit einer Nachricht. Zählt selbst weiter, denn ein Eintrag der Timeline
/// bleibt eine halbe Stunde stehen. Nie mit `fixedSize()`: Auf dem mitlaufenden
/// Text lässt es das ganze Widget leer (iOS 27.2). In Zeilen und in
/// `ViewThatFits`, das ebenso misst, nimmt man `HomeWidgetSizedTime`.
struct HomeWidgetTime: View {
    let time: Date
    let now: Date
    var isPlanned = false

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Self.text(time, now: now, isPlanned: isPlanned)
            .font(.caption2)
            .foregroundStyle(theme.color(.onSurfaceVariant))
            .lineLimit(1)
    }

    /// `isPlanned`: Die Zeit darf in der Zukunft liegen, etwa bei einer
    /// Erinnerung.
    static func text(_ time: Date, now: Date, isPlanned: Bool = false) -> Text {
        guard isRunning(time, now: now) else { return day(time) }
        return Text(
            .currentDate,
            format: .reference(
                // Geht die Uhr des Servers vor, stünde hier „in 1 Minute“.
                to: isPlanned ? time : min(time, now), allowedFields: [.year, .month, .day, .hour, .minute],
                maxFieldCount: 1, thresholdField: .week
            )
        )
    }

    /// Die mitlaufende Angabe nennt nach einer Woche nur noch den Monat.
    fileprivate static func isRunning(_ time: Date, now: Date) -> Bool {
        abs(now.timeIntervalSince(time)) < 6 * 24 * 60 * 60
    }

    fileprivate static func day(_ time: Date) -> Text {
        Text(time, format: .dateTime.day().month(.abbreviated))
    }
}

/// Zeit, so breit wie nötig. Den Platz hält ein unsichtbarer fester Text frei,
/// siehe `HomeWidgetTime`.
struct HomeWidgetSizedTime: View {
    let time: Date
    let now: Date
    var isPlanned = false
    var alignment = HorizontalAlignment.trailing

    var body: some View {
        width
            .font(.caption2)
            .lineLimit(1)
            .fixedSize()
            .hidden()
            .overlay(alignment: Alignment(horizontal: alignment, vertical: .center)) {
                HomeWidgetTime(time: time, now: now, isPlanned: isPlanned)
                    .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
                    .minimumScaleFactor(0.7)
            }
    }

    private var width: Text {
        guard HomeWidgetTime.isRunning(time, now: now) else { return HomeWidgetTime.day(time) }
        return Text(
            isPlanned ? time : min(time, now),
            format: .relative(presentation: .numeric, unitsStyle: .wide)
        )
    }
}

/// Kapsel mit der Zahl der ungelesenen Nachrichten, in den Farben der App
/// (lib/pages/chat_list/unread_bubble.dart).
struct HomeWidgetBadge: View {
    enum Style { case normal, mention, muted }

    let count: Int
    var style = Style.normal

    @ScaledMetric(relativeTo: .caption2) private var minWidth = 18
    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        if count > 0 {
            let (fill, text) = roles
            Text(verbatim: label)
                .font(.caption2)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(theme.onFill(theme.color(text)))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .frame(minWidth: minWidth)
                // Nach dem Rahmen, sonst wird die Kapsel über einem kleinen Bild
                // schmaler als ihr Text.
                .fixedSize()
                .background(theme.fill(theme.color(fill)), in: Capsule())
                .widgetAccentable(style != .muted)
        }
    }

    private var label: String {
        let number = count > 99 ? "99+" : "\(count)"
        return style == .mention ? "@ \(number)" : number
    }

    private var roles: (HomeWidgetColors.Role, HomeWidgetColors.Role) {
        switch style {
        case .normal: (.primary, .onPrimary)
        case .mention: (.error, .onError)
        case .muted: (.primaryContainer, .onPrimaryContainer)
        }
    }
}

extension HomeWidgetBadge {
    init(_ row: HomeWidgetSnapshot.Row) {
        self.init(count: row.unread, style: row.mention ? .mention : row.muted ? .muted : .normal)
    }
}

extension HomeWidgetSnapshot.Row {
    var date: Date { Date(milliseconds: time) }

    /// Darf der Text nicht gezeigt werden, wenigstens dass etwas da ist.
    func shownPreview(_ strings: HomeWidgetStrings) -> String? {
        preview ?? (unread > 0 ? strings[.noPreview] : nil)
    }
}

extension Date {
    init(milliseconds: Int) {
        self.init(timeIntervalSince1970: Double(milliseconds) / 1000)
    }
}

extension View {
    /// Liest eine Zeile als ein Element vor.
    func homeWidgetAccessibility(
        _ row: HomeWidgetSnapshot.Row, strings: HomeWidgetStrings, now: Date
    ) -> some View {
        homeWidgetAccessibility(
            names: [row.title, row.shownPreview(strings)], details: row.spokenState(strings),
            value: HomeWidgetTime.text(row.date, now: now)
        )
    }

    /// Liest eine Zeile oder Kachel als ein Element vor, `names` nur, solange
    /// man sie auch sieht.
    func homeWidgetAccessibility(
        names: [String?], details: [String], value: Text = Text(verbatim: "")
    ) -> some View {
        modifier(
            HomeWidgetAccessibility(names: names.compactMap { $0 }, details: details, value: value)
        )
    }
}

extension HomeWidgetSnapshot.Row {
    /// Zähler, Erwähnung und Stumm in Worten.
    func spokenState(_ strings: HomeWidgetStrings) -> [String] {
        var parts: [String] = []
        if unread > 0 { parts.append("\(strings[.unread]): \(unread)") }
        if mention { parts.append(String(localized: "Mentioned you")) }
        if muted { parts.append(String(localized: "Muted")) }
        return parts
    }
}

private struct HomeWidgetAccessibility: ViewModifier {
    let names: [String]
    let details: [String]
    let value: Text

    @Environment(\.redactionReasons) private var redactionReasons

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }

    /// `privacySensitive()` verdeckt nur, was man sieht: Bei gesperrtem Gerät
    /// läse VoiceOver Name und Vorschau sonst trotzdem vor.
    private var label: String {
        ((redactionReasons.contains(.privacy) ? [] : names) + details).joined(separator: ", ")
    }
}
