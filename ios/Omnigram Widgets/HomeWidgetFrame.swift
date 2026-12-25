//
//  HomeWidgetFrame.swift
//  Omnigram Widgets
//
//  Messenger: Rahmen aller Widgets (Farben, Hintergrund, Sprache, Schrift) und
//  die Zustände ohne Inhalt.
//

import SwiftUI
import WidgetKit

/// Zeigt `content`, sobald jemand angemeldet ist, sonst den passenden Zustand.
struct HomeWidgetFrame<Content: View>: View {
    let entry: HomeWidgetEntry
    @ViewBuilder let content: (HomeWidgetSnapshot) -> Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var systemLocale

    var body: some View {
        let theme = HomeWidgetTheme(
            colors: entry.snapshot?.colors ?? .init(), isDark: colorScheme == .dark,
            isAccented: renderingMode != .fullColor
        )
        Group {
            if let snapshot = entry.snapshot {
                switch snapshot.state {
                case .ready: content(snapshot)
                case .loggedOut: HomeWidgetLoggedOut(text: snapshot.strings[.loggedOut])
                }
            } else {
                HomeWidgetPlaceholder()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(theme.color(.onSurface))
        .containerBackground(theme.color(.background), for: .widget)
        .environment(\.homeWidgetTheme, theme)
        .environment(\.locale, entry.snapshot?.locale.map(Locale.init(identifier:)) ?? systemLocale)
        // Größer passt unter die Überschrift keine ganze Zeile mehr.
        .dynamicTypeSize(...(family == .systemSmall ? .xxxLarge : .accessibility1))
    }
}

/// Titel des Widgets mit der Zahl der ungelesenen Chats.
struct HomeWidgetHeader: View {
    let title: String
    let unread: Int
    /// Liest VoiceOver vor die Zahl (`strings.unread`).
    let unreadLabel: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(theme.color(.primary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            HomeWidgetBadge(count: unread)
                .accessibilityLabel(Text(verbatim: "\(unreadLabel): \(unread)"))
        }
    }
}

/// Ein Satz in der Mitte, wenn es nichts zu zeigen gibt.
struct HomeWidgetMessage: View {
    let text: Text
    let systemImage: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(theme.color(.primary))
                .widgetAccentable()
                .accessibilityHidden(true)
            text
                .font(.footnote)
                .foregroundStyle(theme.color(.onSurfaceVariant))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct HomeWidgetLoggedOut: View {
    let text: String

    var body: some View {
        HomeWidgetMessage(
            // Vor dem ersten Start der App gibt es noch keine Texte von ihr.
            text: text.isEmpty ? Text("Sign in to Omnigram") : Text(text),
            systemImage: "bubble.left.and.bubble.right.fill"
        )
    }
}

/// `privacy: "counts"` in Widgets, die sonst Namen zeigen.
struct HomeWidgetCounts: View {
    let count: Int
    let label: String
    let hint: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(count, format: .number)
                .font(.system(.largeTitle, design: .rounded))
                .fontWeight(.bold)
                .foregroundStyle(theme.color(.primary))
                .widgetAccentable()
            Text(label)
                .font(.subheadline)
            Text(hint)
                .font(.footnote)
                .foregroundStyle(theme.color(.onSurfaceVariant))
                .lineLimit(2)
        }
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Umrisse einer Liste, solange noch nichts geladen ist.
struct HomeWidgetPlaceholder: View {
    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<(family == .systemLarge ? 6 : 2), id: \.self) { _ in
                HStack(spacing: 10) {
                    Circle().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 6) {
                        Capsule().frame(maxWidth: 90).frame(height: 10)
                        Capsule().frame(maxWidth: 180).frame(height: 8)
                    }
                }
            }
        }
        .foregroundStyle(theme.fill(theme.color(.surface)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}
