//
//  SpacesWidget.swift
//  Omnigram Widgets
//
//  Messenger: Spaces mit der Zahl ihrer ungelesenen Chats, klein nur einer.
//

import AppIntents
import SwiftUI
import WidgetKit

struct SpacesWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "Spaces",
            intent: SpacesConfiguration.self,
            provider: HomeWidgetConfiguredProvider(
                avatarSize: HomeWidgetTile.maxAvatarSize, refreshing: .unread
            ) { snapshot, configuration, family in
                configuration.tiles(snapshot, family).compactMap(\.avatar.source)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry.base) { snapshot in
                SpacesContent(
                    configuration: entry.configuration, snapshot: snapshot,
                    images: entry.base.images
                )
            }
        }
        .configurationDisplayName("Spaces")
        .description("Your spaces and what is unread in them.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SpacesConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Spaces"
    static let description = IntentDescription(
        "Choose which spaces the widget shows. Without a choice, it shows the first ones."
    )

    @Parameter(
        title: "Spaces",
        size: [
            .systemSmall: IntentCollectionSize(min: 0, max: 1),
            .systemMedium: IntentCollectionSize(min: 0, max: 8),
            .systemLarge: IntentCollectionSize(min: 0, max: 9),
        ]
    )
    var spaces: [SpaceEntity]?

    fileprivate func tiles(
        _ snapshot: HomeWidgetSnapshot, _ family: WidgetFamily
    ) -> [HomeWidgetSnapshot.Space] {
        snapshot.spaces(spaces?.map(\.id) ?? [], first: HomeWidgetTileCount.max(family))
    }
}

private struct SpacesContent: View {
    let configuration: SpacesConfiguration
    let snapshot: HomeWidgetSnapshot
    let images: HomeWidgetImages

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let strings = snapshot.strings
        let spaces = configuration.tiles(snapshot, family)
        Group {
            if snapshot.privacy == .counts {
                VStack(alignment: .leading, spacing: 4) {
                    HomeWidgetHeader(title: strings[.spaces])
                    HomeWidgetCounts(
                        count: snapshot.unread.chats, label: strings[.unread],
                        hint: strings[.hidden]
                    )
                }
            } else if spaces.isEmpty {
                HomeWidgetMessage(
                    text: Text(snapshot.spaces.isEmpty ? strings[.noSpaces] : strings[.gone]),
                    systemImage: "square.grid.2x2"
                )
            } else {
                HomeWidgetTiles(items: spaces) { space, size in
                    let unread = snapshot.unread(in: space)
                    HomeWidgetTileLink(url: space.url) {
                        HomeWidgetTile(
                            title: space.title, avatar: space.avatar,
                            image: images[space.avatar.source], size: size, isSpace: true,
                            badge: HomeWidgetBadge(count: unread)
                        )
                        .homeWidgetAccessibility(
                            names: [space.title],
                            details: unread > 0 ? ["\(strings[.unread]): \(unread)"] : []
                        )
                    }
                }
                // Größer verdeckt der Zähler das Bild.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .widgetURL((family == .systemSmall ? spaces.first?.url : nil) ?? HomeWidgetLink.chats)
    }
}
