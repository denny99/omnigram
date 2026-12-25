//
//  GamingWidget.swift
//  Omnigram Widgets
//
//  Messenger: Wer gerade auf Steam spielt und wer im TeamSpeak sitzt.
//

import SwiftUI
import WidgetKit

struct GamingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "Gaming",
            provider: HomeWidgetProvider(refreshing: .gaming) { snapshot, family in
                (snapshot.gaming?.present ?? [])
                    .prefix(GamingContent.maxRows(family)).compactMap(\.avatar?.source)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                GamingContent(snapshot: snapshot, images: entry.images, now: entry.date)
            }
        }
        .configurationDisplayName("Who's Around")
        .description("Which friends are playing and who is in voice.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular])
    }
}

extension HomeWidgetSnapshot.Gaming.Presence {
    fileprivate var avatar: HomeWidgetSnapshot.Avatar? {
        if case .playing(let friend, _) = self { friend.avatar } else { nil }
    }

    /// Wer da ist.
    fileprivate func who(_ locale: Locale) -> String {
        switch self {
        case .playing(let friend, _):
            friend.title
        case .talking(let voice):
            voice.people.formatted(.list(type: .and, width: .narrow).locale(locale))
        }
    }
}

private struct GamingContent: View {
    let snapshot: HomeWidgetSnapshot
    let images: HomeWidgetImages
    let now: Date

    @Environment(\.widgetFamily) private var family

    /// Mehr passt auch bei kleiner Schrift nicht hinein.
    static func maxRows(_ family: WidgetFamily) -> Int {
        switch family {
        case .systemSmall, .systemMedium: 3
        case .accessoryRectangular: 2
        default: 8
        }
    }

    var body: some View {
        let strings = snapshot.strings
        let present = snapshot.gaming?.present ?? []
        let shown = Array(present.prefix(Self.maxRows(family)))
        Group {
            if snapshot.privacy == .counts {
                HomeWidgetHidden(strings: strings)
            } else if family == .accessoryRectangular {
                if present.isEmpty {
                    HomeWidgetMessage(
                        text: Text(strings[.nobodyPlaying]), systemImage: "gamecontroller"
                    )
                } else {
                    GamingAccessory(present: shown, strings: strings)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        HomeWidgetHeader(title: strings[.gaming])
                        if family != .systemSmall {
                            GamingUpdated(snapshot: snapshot, now: now)
                        }
                    }
                    if present.isEmpty {
                        HomeWidgetMessage(
                            text: Text(strings[.nobodyPlaying]), systemImage: "gamecontroller"
                        )
                    } else {
                        HomeWidgetRows(items: shown, url: \.url) {
                            GamingRow(presence: $0, strings: strings, images: images)
                        }
                    }
                    if family == .systemSmall {
                        GamingUpdated(snapshot: snapshot, now: now)
                    }
                }
            }
        }
        // Klein gibt es nur ein Ziel, bei mehreren wäre es geraten.
        .widgetURL(present.count == 1 ? present[0].url : HomeWidgetLink.chats)
    }
}

/// Fehlt, wenn es weder Steam noch TeamSpeak gibt.
private struct GamingUpdated: View {
    let snapshot: HomeWidgetSnapshot
    let now: Date

    var body: some View {
        if let time = snapshot.gaming?.updatedAt {
            HomeWidgetUpdated(time: time, strings: snapshot.strings, now: now)
        }
    }
}

private struct GamingRow: View {
    let presence: HomeWidgetSnapshot.Gaming.Presence
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages

    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var locale

    var body: some View {
        let size: CGFloat = family == .systemSmall ? 26 : 36
        let who = presence.who(locale)
        HStack(spacing: family == .systemSmall ? 8 : 10) {
            switch presence {
            case .playing(let friend, let game):
                HomeWidgetAvatar(
                    avatar: friend.avatar, image: images[friend.avatar.source], size: size
                )
                GamingLines(title: who, detail: game)
                    .homeWidgetAccessibility(names: [who, game], details: [])
            case .talking(let voice):
                GamingVoiceSymbol(size: size)
                GamingLines(title: who, detail: "\(strings[.voice]) · \(voice.title)")
                    .homeWidgetAccessibility(names: [who, voice.title], details: [strings[.voice]])
            }
            Spacer(minLength: 0)
        }
    }
}

private struct GamingLines: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HomeWidgetTitle(title: title, isUnread: false)
            HomeWidgetPreview(text: detail)
        }
    }
}

/// Steht, wo sonst das Bild einer Person steht.
private struct GamingVoiceSymbol: View {
    let size: CGFloat

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Image(systemName: "headphones")
            .font(.system(size: size * 0.45, weight: .medium))
            .foregroundStyle(theme.onFill(theme.color(.onPrimaryContainer)))
            .widgetAccentable()
            .frame(width: size, height: size)
            .background(theme.fill(theme.color(.primaryContainer)), in: Circle())
            .accessibilityHidden(true)
    }
}

private struct GamingAccessory: View {
    let present: [HomeWidgetSnapshot.Gaming.Presence]
    let strings: HomeWidgetStrings

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "gamecontroller.fill")
                Text(strings[.gaming])
            }
            .font(.caption)
            .widgetAccentable()
            ForEach(present) { presence in
                HStack(spacing: 4) {
                    if case .talking = presence {
                        Image(systemName: "headphones")
                            .font(.caption)
                    }
                    Text(line(presence))
                        .font(.headline)
                        .privacySensitive()
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .homeWidgetAccessibility(names: present.map(line), details: [strings[.gaming]])
    }

    private func line(_ presence: HomeWidgetSnapshot.Gaming.Presence) -> String {
        let who = presence.who(locale)
        return switch presence {
        case .playing(_, let game): "\(who) · \(game)"
        case .talking: who
        }
    }
}
