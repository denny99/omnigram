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
    /// `false`: Das Widget geht auch abgemeldet und vor dem ersten Start. Dann
    /// können alle Texte und Farben fehlen.
    var needsAccount = true
    @ViewBuilder let content: (HomeWidgetSnapshot) -> Content

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var systemLocale

    var body: some View {
        let theme = HomeWidgetTheme(
            colors: entry.snapshot?.colors ?? .init(), isDark: colorScheme == .dark,
            isAccented: renderingMode != .fullColor, isVibrant: renderingMode == .vibrant
        )
        Group {
            if !needsAccount {
                content(entry.snapshot ?? .loggedOut)
            } else if let snapshot = entry.snapshot {
                switch snapshot.state {
                case .ready: content(snapshot)
                case .loggedOut: HomeWidgetLoggedOut(text: snapshot.strings[.loggedOut])
                }
            } else {
                HomeWidgetPlaceholder()
            }
        }
        .frame(
            maxWidth: .infinity, maxHeight: .infinity,
            alignment: family == .accessoryCircular ? .center : .topLeading
        )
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
    let title: Text
    var unread = 0
    /// Liest VoiceOver vor die Zahl (`strings.unread`).
    var unreadLabel = ""
    /// Der Titel ist selbst ein Name, etwa ein Space oder ein Postfach.
    var isPrivate = false

    init(title: Text) {
        self.title = title
    }

    init(title: String, unread: Int = 0, unreadLabel: String = "", isPrivate: Bool = false) {
        self.title = Text(title)
        self.unread = unread
        self.unreadLabel = unreadLabel
        self.isPrivate = isPrivate
    }

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.redactionReasons) private var redactionReasons

    var body: some View {
        HStack(spacing: 6) {
            title
                .font(.headline)
                .foregroundStyle(theme.color(.primary))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .widgetAccentable()
                .privacySensitive(isPrivate)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHidden(isPrivate && redactionReasons.contains(.privacy))
            Spacer(minLength: 0)
            HomeWidgetBadge(count: unread)
                .accessibilityLabel(Text(verbatim: "\(unreadLabel): \(unread)"))
        }
    }
}

/// „Stand 14:05“, wo Werte vom Server kommen und alt sein können.
struct HomeWidgetUpdated: View {
    let time: Int
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        Text(strings.updated(time, now: now, locale: locale))
            .font(.caption2)
            .foregroundStyle(theme.color(.onSurfaceVariant))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

/// Ein Satz in der Mitte, wenn es nichts zu zeigen gibt. Auf dem Sperrbildschirm
/// so viel davon, wie hineinpasst.
struct HomeWidgetMessage: View {
    let text: Text
    let systemImage: String

    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            Label { text } icon: { Image(systemName: systemImage) }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: systemImage)
                    .font(.title2)
                    .widgetAccentable()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        case .accessoryRectangular:
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                text
                    .minimumScaleFactor(0.7)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        default:
            HomeWidgetCenteredMessage(text: text, systemImage: systemImage)
        }
    }
}

private struct HomeWidgetCenteredMessage: View {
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

/// `privacy: "counts"` in Widgets, bei denen auch keine Zahl übrig bleibt.
struct HomeWidgetHidden: View {
    let strings: HomeWidgetStrings

    var body: some View {
        HomeWidgetMessage(text: Text(strings[.hidden]), systemImage: "eye.slash")
    }
}

/// `privacy: "counts"` in Widgets, die sonst Namen zeigen.
struct HomeWidgetCounts: View {
    let count: Int
    let label: String
    var hint: String?

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.widgetFamily) private var family

    var body: some View {
        // Groß hinge es sonst verloren am linken Rand.
        let isCentered = family == .systemLarge
        VStack(alignment: isCentered ? .center : .leading, spacing: 2) {
            Text(count, format: .number)
                .font(.system(.largeTitle, design: .rounded))
                .fontWeight(.bold)
                .foregroundStyle(theme.color(.primary))
                .widgetAccentable()
            Text(label)
                .font(.subheadline)
            if let hint {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(theme.color(.onSurfaceVariant))
                    .lineLimit(2)
            }
        }
        .minimumScaleFactor(0.7)
        .frame(
            maxWidth: .infinity, maxHeight: .infinity, alignment: isCentered ? .center : .leading
        )
        .accessibilityElement(children: .combine)
    }
}

/// Umrisse, solange noch nichts geladen ist.
struct HomeWidgetPlaceholder: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryInline:
            // Zeichnet nur Text und Symbole.
            Image(systemName: "bubble.left")
                .accessibilityHidden(true)
        case .accessoryCircular:
            AccessoryWidgetBackground()
                .accessibilityHidden(true)
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 8) {
                Capsule().frame(maxWidth: 80).frame(height: 10)
                Capsule().frame(maxWidth: 130).frame(height: 8)
            }
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityHidden(true)
        default:
            HomeWidgetListPlaceholder()
        }
    }
}

/// Umrisse einer Liste.
private struct HomeWidgetListPlaceholder: View {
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
