//
//  PeopleWidget.swift
//  Omnigram Widgets
//
//  Messenger: Personen zum Antippen, klein nur eine.
//

import AppIntents
import SwiftUI
import WidgetKit

struct PeopleWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "People",
            intent: PeopleConfiguration.self,
            provider: HomeWidgetConfiguredProvider(
                avatarSize: HomeWidgetTile.maxAvatarSize, refreshing: .unread
            ) { snapshot, configuration, family in
                configuration.rows(snapshot, family).flatMap(\.imageSources)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry.base) { snapshot in
                PeopleContent(
                    configuration: entry.configuration, snapshot: snapshot,
                    images: entry.base.images
                )
            }
        }
        .configurationDisplayName("People")
        .description("Open a chat with your favorite people.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct PeopleConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "People"
    static let description = IntentDescription(
        "Choose who the widget shows. Without a choice, it shows your favorites and latest chats."
    )

    @Parameter(
        title: "People",
        size: [
            .systemSmall: IntentCollectionSize(min: 0, max: 1),
            .systemMedium: IntentCollectionSize(min: 0, max: 8),
            .systemLarge: IntentCollectionSize(min: 0, max: 9),
        ]
    )
    var people: [PersonEntity]?

    fileprivate func rows(
        _ snapshot: HomeWidgetSnapshot, _ family: WidgetFamily
    ) -> [HomeWidgetSnapshot.Row] {
        snapshot.people(people?.map(\.id) ?? [], first: HomeWidgetTileCount.max(family))
    }
}

private struct PeopleContent: View {
    let configuration: PeopleConfiguration
    let snapshot: HomeWidgetSnapshot
    let images: HomeWidgetImages

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let strings = snapshot.strings
        let rows = configuration.rows(snapshot, family)
        Group {
            if snapshot.privacy == .counts {
                VStack(alignment: .leading, spacing: 4) {
                    HomeWidgetHeader(title: strings[.people])
                    HomeWidgetCounts(
                        count: snapshot.unread.chats, label: strings[.unread],
                        hint: strings[.hidden]
                    )
                }
            } else if rows.isEmpty {
                HomeWidgetMessage(
                    text: Text(snapshot.people.isEmpty ? strings[.noChats] : strings[.gone]),
                    systemImage: "person.crop.circle"
                )
            } else {
                HomeWidgetTiles(items: rows) { row, size in
                    HomeWidgetTileLink(url: row.url) {
                        HomeWidgetTile(
                            title: row.title, avatar: row.avatar, image: images[row.avatar.source],
                            logo: images[row.logoSource], size: size, badge: HomeWidgetBadge(row)
                        )
                        .homeWidgetAccessibility(
                            names: [row.title], details: row.spokenState(strings)
                        )
                    }
                }
                // Größer verdeckt der Zähler das Bild.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .widgetURL((family == .systemSmall ? rows.first?.url : nil) ?? HomeWidgetLink.chats)
    }
}
