//
//  UnreadWidget.swift
//  Omnigram Widgets
//
//  Messenger: Wie viele Chats ungelesen sind, auch auf dem Sperrbildschirm.
//

import SwiftUI
import WidgetKit

struct UnreadWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "Unread",
            provider: HomeWidgetProvider(refreshing: .unread) { _, _ in [] }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                UnreadContent(snapshot: snapshot)
            }
        }
        .configurationDisplayName("Unread")
        .description("How many chats are unread.")
        .supportedFamilies([
            .systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline,
        ])
    }
}

private struct UnreadContent: View {
    let snapshot: HomeWidgetSnapshot

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let strings = snapshot.strings
        let unread = snapshot.unread
        Group {
            if unread.chats == 0 {
                HomeWidgetMessage(text: Text(strings[.allRead]), systemImage: "checkmark.circle")
            } else {
                switch family {
                case .accessoryInline:
                    UnreadInline(unread: unread, label: strings[.unread])
                case .accessoryCircular:
                    UnreadCircle(unread: unread, label: strings[.unread])
                case .accessoryRectangular:
                    UnreadNames(snapshot: snapshot)
                default:
                    UnreadCount(unread: unread, label: strings[.unread])
                }
            }
        }
        .widgetURL(snapshot.onlyUnreadChat?.url ?? HomeWidgetLink.chats)
    }
}

extension HomeWidgetSnapshot.Unread {
    /// Eine Erwähnung geht vor.
    fileprivate var symbol: String { mentions > 0 ? "at" : "bubble.left.fill" }

    fileprivate func spoken(_ label: String) -> String {
        var parts = ["\(label): \(chats)"]
        if mentions > 0 { parts.append("\(String(localized: "Mentioned you")): \(mentions)") }
        return parts.joined(separator: ", ")
    }
}

private struct UnreadCount: View {
    let unread: HomeWidgetSnapshot.Unread
    let label: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "bubble.left.fill")
                    .font(.title3)
                    .foregroundStyle(theme.color(.primary))
                    .widgetAccentable()
                Spacer(minLength: 0)
                HomeWidgetBadge(count: unread.mentions, style: .mention)
            }
            Spacer(minLength: 0)
            HomeWidgetCounts(count: unread.chats, label: label)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unread.spoken(label))
    }
}

private struct UnreadCircle: View {
    let unread: HomeWidgetSnapshot.Unread
    let label: String

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: unread.symbol)
                    .font(.caption)
                    .widgetAccentable()
                Text(unread.chats, format: .number)
                    .font(.system(.title2, design: .rounded))
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unread.spoken(label))
    }
}

private struct UnreadInline: View {
    let unread: HomeWidgetSnapshot.Unread
    let label: String

    var body: some View {
        // Hier zeichnet das System nur ein Symbol und einen Text.
        Label {
            Text(verbatim: "\(unread.chats) \(label)")
        } icon: {
            Image(systemName: unread.symbol)
        }
        .accessibilityLabel(unread.spoken(label))
    }
}

/// Zahl und die obersten Namen dazu.
private struct UnreadNames: View {
    let snapshot: HomeWidgetSnapshot

    @Environment(\.locale) private var locale

    var body: some View {
        let strings = snapshot.strings
        let label = strings[.unread]
        let names = snapshot.topUnread(3).map(\.title)
            .formatted(.list(type: .and, width: .narrow).locale(locale))
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: snapshot.unread.symbol)
                Text(verbatim: "\(snapshot.unread.chats) \(label)")
            }
            .font(.headline)
            .widgetAccentable()
            if snapshot.privacy == .counts {
                Text(strings[.hidden])
                    .foregroundStyle(.secondary)
            } else if !names.isEmpty {
                Text(names)
                    .lineLimit(2)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .homeWidgetAccessibility(
            names: names.isEmpty ? [] : [names],
            details: [snapshot.unread.spoken(label)]
        )
    }
}
