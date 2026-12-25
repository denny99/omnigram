//
//  ChatListWidget.swift
//  Omnigram Widgets
//
//  Messenger: Die neuesten Chats, klein nur der oberste.
//

import SwiftUI
import WidgetKit

struct ChatListWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "ChatList",
            provider: HomeWidgetProvider { snapshot, family in
                snapshot.chats.prefix(ChatListContent.maxRows(family)).flatMap(\.imageSources)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                ChatListContent(snapshot: snapshot, images: entry.images, now: entry.date)
            }
        }
        .configurationDisplayName("Chats")
        .description("Your latest chats and what is unread.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct ChatListContent: View {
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
        family == .systemSmall ? snapshot.chats.first?.url : nil
    }

    var body: some View {
        let strings = snapshot.strings
        VStack(alignment: .leading, spacing: 4) {
            HomeWidgetHeader(
                title: strings[.chats],
                unread: snapshot.privacy == .counts ? 0 : snapshot.unread.chats,
                unreadLabel: strings[.unread]
            )
            if snapshot.privacy == .counts {
                HomeWidgetCounts(
                    count: snapshot.unread.chats, label: strings[.unread], hint: strings[.hidden]
                )
            } else if snapshot.chats.isEmpty {
                HomeWidgetMessage(text: Text(strings[.noChats]), systemImage: "bubble.left")
            } else if family == .systemSmall {
                ChatListTopRow(row: snapshot.chats[0], strings: strings, images: images, now: now)
            } else {
                ChatListRows(
                    chats: snapshot.chats.prefix(Self.maxRows(family)), strings: strings,
                    images: images, now: now
                )
            }
        }
        // Klein gibt es nur ein Ziel, `Link` wirkt dort nicht.
        .widgetURL(topRowURL ?? HomeWidgetLink.chats)
    }
}

/// So viele Zeilen, wie bei der eingestellten Schriftgröße ganz hineinpassen.
private struct ChatListRows: View {
    let chats: ArraySlice<HomeWidgetSnapshot.Row>
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages
    let now: Date

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach((1...chats.count).reversed(), id: \.self) { count in
                VStack(spacing: 0) {
                    ForEach(chats.prefix(count)) { row in
                        Link(destination: row.url) {
                            HomeWidgetRow(row: row, strings: strings, images: images, now: now)
                                .padding(.vertical, 3)
                                // Ist die Liste abgeschnitten, füllen die
                                // Zeilen den Rest der Höhe.
                                .frame(maxHeight: count < chats.count ? .infinity : nil)
                                .contentShape(Rectangle())
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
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
