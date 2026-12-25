//
//  ChatListWidget.swift
//  Omnigram Widgets
//
//  Messenger: Die neuesten Chats eines Filters, klein nur der oberste.
//

import AppIntents
import SwiftUI
import WidgetKit

struct ChatListWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "ChatList",
            intent: ChatListConfiguration.self,
            provider: HomeWidgetConfiguredProvider(refreshing: .unread) {
                snapshot, configuration, family in
                snapshot.chats(in: configuration.filter?.id).chats
                    .prefix(ChatListContent.maxRows(family)).flatMap(\.imageSources)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry.base) { snapshot in
                ChatListContent(
                    selection: snapshot.chats(in: entry.configuration.filter?.id),
                    snapshot: snapshot, images: entry.base.images, now: entry.date
                )
            }
        }
        .configurationDisplayName("Chats")
        .description("Your latest chats and what is unread.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ChatListConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Chats"
    static let description = IntentDescription("Choose which chats the widget shows.")

    @Parameter(title: "Chats") var filter: ChatFilterEntity?
}

private struct ChatListContent: View {
    let selection: HomeWidgetSnapshot.FilteredChats
    let snapshot: HomeWidgetSnapshot
    let images: HomeWidgetImages
    let now: Date

    @Environment(\.widgetFamily) private var family

    /// Mehr passt auch bei kleiner Schrift nicht hinein.
    static func maxRows(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 3
        default: 9
        }
    }

    private var topRowURL: URL? {
        family == .systemSmall ? selection.chats.first?.url : nil
    }

    var body: some View {
        let strings = snapshot.strings
        VStack(alignment: .leading, spacing: 4) {
            HomeWidgetHeader(
                // Ohne Namen gibt es auch keine Filter.
                title: snapshot.privacy == .counts ? strings[.chats] : selection.title,
                unread: snapshot.privacy == .counts ? 0 : selection.unread,
                unreadLabel: strings[.unread],
                isPrivate: selection.isPrivate
            )
            if snapshot.privacy == .counts {
                HomeWidgetCounts(
                    count: snapshot.unread.chats, label: strings[.unread], hint: strings[.hidden]
                )
            } else if let top = selection.chats.first {
                if family == .systemSmall {
                    ChatListTopRow(row: top, strings: strings, images: images, now: now)
                } else {
                    HomeWidgetRows(
                        items: Array(selection.chats.prefix(Self.maxRows(family))), url: \.url
                    ) { row in
                        HomeWidgetRow(row: row, strings: strings, images: images, now: now)
                    }
                }
            } else {
                HomeWidgetMessage(
                    text: Text(strings[selection.emptyText]),
                    systemImage: selection.emptyText == .allRead ? "checkmark.circle" : "bubble.left"
                )
            }
        }
        // Klein gibt es nur ein Ziel, `Link` wirkt dort nicht.
        .widgetURL(topRowURL ?? HomeWidgetLink.chats)
    }
}

/// Der oberste Chat im kleinen Widget, mit mehr Platz für die Vorschau.
private struct ChatListTopRow: View {
    let row: HomeWidgetSnapshot.Row
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HomeWidgetAvatar(
                    avatar: row.avatar, image: images[row.avatar.source],
                    logo: images[row.logoSource], size: 36
                )
                VStack(alignment: .leading, spacing: 1) {
                    HomeWidgetTitle(title: row.title, isUnread: row.unread > 0)
                    HomeWidgetTime(time: row.date, now: now)
                        .minimumScaleFactor(0.7)
                }
            }
            HStack(alignment: .bottom, spacing: 4) {
                HomeWidgetPreview(text: row.shownPreview(strings), lineLimit: 3)
                Spacer(minLength: 0)
                HomeWidgetBadge(row)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .homeWidgetAccessibility(row, strings: strings, now: now)
    }
}
