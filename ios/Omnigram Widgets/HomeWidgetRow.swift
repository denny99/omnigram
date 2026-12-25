//
//  HomeWidgetRow.swift
//  Omnigram Widgets
//
//  Messenger: Eine Zeile der Chatliste und ihre Teile: Name, Vorschau, Zeit
//  und Zähler.
//

import SwiftUI
import WidgetKit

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
                    HomeWidgetTime(time: row.date, now: now)
                        .fixedSize()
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

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Text(title)
            .font(.subheadline)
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

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        if let text {
            Text(text)
                .font(.footnote)
                .foregroundStyle(theme.color(.onSurfaceVariant))
                .lineLimit(lineLimit)
                .privacySensitive()
        }
    }
}

/// Zeit einer Nachricht. Zählt selbst weiter, denn ein Eintrag der Timeline
/// bleibt eine halbe Stunde stehen.
struct HomeWidgetTime: View {
    let time: Date
    let now: Date

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Self.text(time, now: now)
            .font(.caption2)
            .foregroundStyle(theme.color(.onSurfaceVariant))
            .lineLimit(1)
    }

    static func text(_ time: Date, now: Date) -> Text {
        guard now.timeIntervalSince(time) < 6 * 24 * 60 * 60 else {
            // Die mitlaufende Angabe nennt nach einer Woche nur noch den Monat.
            return Text(time, format: .dateTime.day().month(.abbreviated))
        }
        return Text(
            .currentDate,
            format: .reference(
                // Geht die Uhr des Servers vor, stünde hier „in 1 Minute“.
                to: min(time, now), allowedFields: [.year, .month, .day, .hour, .minute],
                maxFieldCount: 1, thresholdField: .week
            )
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
                .fixedSize()
                .foregroundStyle(theme.onFill(theme.color(text)))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .frame(minWidth: minWidth)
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
        modifier(HomeWidgetRowAccessibility(row: row, strings: strings, now: now))
    }
}

private struct HomeWidgetRowAccessibility: ViewModifier {
    let row: HomeWidgetSnapshot.Row
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.redactionReasons) private var redactionReasons

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(HomeWidgetTime.text(row.date, now: now))
    }

    /// `privacySensitive()` verdeckt nur, was man sieht: Bei gesperrtem Gerät
    /// läse VoiceOver Name und Vorschau sonst trotzdem vor.
    private var label: String {
        var parts: [String?] = []
        if !redactionReasons.contains(.privacy) {
            parts += [row.title, row.shownPreview(strings)]
        }
        if row.unread > 0 { parts.append("\(strings[.unread]): \(row.unread)") }
        if row.mention { parts.append(String(localized: "Mentioned you")) }
        if row.muted { parts.append(String(localized: "Muted")) }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}
