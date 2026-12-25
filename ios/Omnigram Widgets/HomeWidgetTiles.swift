//
//  HomeWidgetTiles.swift
//  Omnigram Widgets
//
//  Messenger: Bilder mit Namen darunter, für Personen und Spaces. Klein zeigt
//  nur eins mit `widgetURL`: Ab welcher iOS-Version `Link` dort wirkt, steht
//  nirgends, und ein Knopf (`OpenURLIntent`) öffnet nur Universal Links.
//

import SwiftUI
import WidgetKit

/// Verteilt die Felder auf Zeilen und nutzt den Platz mit möglichst großen
/// Bildern.
struct HomeWidgetTiles<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    /// Bekommt die Kantenlänge des Bildes.
    @ViewBuilder let tile: (Item, CGFloat) -> Tile

    @Environment(\.widgetFamily) private var family
    @ScaledMetric(relativeTo: .caption) private var nameHeight = 16

    var body: some View {
        let columns = Self.columns(items.count, family)
        let lines = stride(from: 0, to: items.count, by: columns).map {
            Line(items: Array(items[$0..<min($0 + columns, items.count)]))
        }
        GeometryReader { proxy in
            let width = (proxy.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            let height = (proxy.size.height - spacing * CGFloat(max(lines.count, 1) - 1))
                / CGFloat(max(lines.count, 1))
            let size = max(
                min(width * 0.9, height - nameHeight - HomeWidgetTile.spacing,
                    HomeWidgetTile.maxAvatarSize),
                16
            )
            VStack(spacing: spacing) {
                ForEach(lines) { line in
                    HStack(spacing: spacing) {
                        ForEach(line.items) { item in
                            tile(item, size).frame(width: width)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var spacing: CGFloat { 8 }

    private struct Line: Identifiable {
        let items: [Item]
        var id: Item.ID { items[0].id }
    }

    private static func columns(_ count: Int, _ family: WidgetFamily) -> Int {
        let columns = switch family {
        case .systemSmall: 1
        case .systemMedium: count <= 4 ? count : (count + 1) / 2
        default: count <= 4 ? min(count, 2) : 3
        }
        return max(columns, 1)
    }
}

enum HomeWidgetTileCount {
    static func max(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 8
        default: 9
        }
    }
}

/// Ziel eines Feldes oder einer Zeile. Klein und auf dem Sperrbildschirm gibt es
/// keins, dort gilt `widgetURL`.
struct HomeWidgetTileLink<Content: View>: View {
    let url: URL
    @ViewBuilder let content: Content

    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemMedium, .systemLarge, .systemExtraLarge:
            Link(destination: url) { content }
        default:
            content
        }
    }
}

/// Bild mit Zähler, darunter der Name.
struct HomeWidgetTile: View {
    let title: String
    let avatar: HomeWidgetSnapshot.Avatar
    let image: CGImage?
    var logo: CGImage?
    let size: CGFloat
    var isSpace = false
    let badge: HomeWidgetBadge

    static let spacing: CGFloat = 4
    /// Auch die Größe, in der der Provider die Bilder lädt.
    static let maxAvatarSize: CGFloat = 88

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        VStack(spacing: Self.spacing) {
            HomeWidgetAvatar(avatar: avatar, image: image, logo: logo, size: size, isSpace: isSpace)
                .overlay(alignment: .topTrailing) {
                    if badge.count > 0 {
                        badge
                            .padding(1.5)
                            .background(theme.ring, in: Capsule())
                            .offset(x: 5, y: -4)
                    }
                }
            Text(title)
                .font(.caption)
                .fontWeight(badge.count > 0 ? .semibold : .regular)
                // Ausdrücklich, sonst färbt `Link` den Namen wie einen Link.
                .foregroundStyle(theme.color(.onSurface))
                .lineLimit(1)
                .privacySensitive()
        }
        .contentShape(Rectangle())
    }
}
