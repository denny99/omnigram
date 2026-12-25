//
//  NetworksWidget.swift
//  Omnigram Widgets
//
//  Messenger: Ob die Bridges verbunden sind, getrennte zuerst.
//

import SwiftUI
import WidgetKit

struct NetworksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "Networks",
            provider: HomeWidgetProvider(refreshing: .networks) { snapshot, _ in
                snapshot.networks.compactMap(\.logoSource)
            }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                NetworksContent(snapshot: snapshot, images: entry.images, now: entry.date)
                    .widgetURL(HomeWidgetLink.networks)
            }
        }
        .configurationDisplayName("Networks")
        .description("Whether your networks are connected.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

extension HomeWidgetSnapshot.Network {
    fileprivate var logoSource: HomeWidgetImages.Source? { logo.map { .logo($0) } }
}

/// Farbe und Symbol: Getönt bleibt nur das Symbol.
extension HomeWidgetSnapshot.Network.State {
    fileprivate var symbol: String {
        switch self {
        case .connected: "checkmark.circle.fill"
        case .disconnected: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle.fill"
        }
    }

    fileprivate var color: HomeWidgetColors.Role {
        switch self {
        case .connected: .success
        case .disconnected: .error
        case .unknown: .onSurfaceVariant
        }
    }

    fileprivate var text: HomeWidgetStrings.Key {
        switch self {
        case .connected: .connected
        case .disconnected: .disconnected
        case .unknown: .unknown
        }
    }
}

private struct NetworksContent: View {
    let snapshot: HomeWidgetSnapshot
    let images: HomeWidgetImages
    let now: Date

    @Environment(\.widgetFamily) private var family

    var body: some View {
        let strings = snapshot.strings
        let networks = snapshot.networks.byUrgency
        if let summary = snapshot.networks.summary {
            let status = NetworksStatus(
                state: summary.state, titles: summary.titles, strings: strings
            )
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 4) {
                    HomeWidgetHeader(title: strings[.networks])
                    // Die Erinnerung geht vor der zweiten Zeile mit Logos.
                    ViewThatFits(in: .vertical) {
                        ForEach(NetworksLayout.small, id: \.self) { layout in
                            VStack(alignment: .leading, spacing: 6) {
                                status
                                NetworksLogos(
                                    networks: networks, lines: layout.lines, strings: strings,
                                    images: images
                                )
                                if layout.hasReminder, let reminder = snapshot.reminder {
                                    NetworksReminder(reminder: reminder, now: now)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        HomeWidgetHeader(title: strings[.networks])
                        status
                        Spacer(minLength: 0)
                        if let reminder = snapshot.reminder {
                            NetworksReminder(reminder: reminder, now: now)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .trailing, spacing: 6) {
                        if let time = snapshot.networks.checkedAt {
                            HomeWidgetUpdated(time: time, strings: strings, now: now)
                        }
                        ViewThatFits(in: .vertical) {
                            ForEach([4, 3, 2, 1], id: \.self) { lines in
                                NetworksLogos(
                                    networks: networks, lines: lines, strings: strings,
                                    images: images
                                )
                            }
                        }
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        } else {
            HomeWidgetMessage(text: Text(strings[.homeNothing]), systemImage: "network")
        }
    }
}

private struct NetworksLayout: Hashable {
    let lines: Int
    let hasReminder: Bool

    static let small = [
        NetworksLayout(lines: 3, hasReminder: true), NetworksLayout(lines: 2, hasReminder: true),
        NetworksLayout(lines: 1, hasReminder: true), NetworksLayout(lines: 2, hasReminder: false),
        NetworksLayout(lines: 1, hasReminder: false),
    ]
}

/// Der schlechteste Zustand in Worten und wer ihn hat.
private struct NetworksStatus: View {
    let state: HomeWidgetSnapshot.Network.State
    let titles: [String]
    let strings: HomeWidgetStrings

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: state.symbol)
                Text(strings[state == .connected ? .allConnected : state.text])
            }
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(theme.color(state.color))
            .lineLimit(1)
            .widgetAccentable()
            if state != .connected {
                Text(titles.formatted(.list(type: .and, width: .narrow).locale(locale)))
                    .font(.footnote)
                    .lineLimit(2)
            }
        }
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

/// Die Logos in Reihen zu vier, jedes mit seinem Zustand.
private struct NetworksLogos: View {
    let networks: [HomeWidgetSnapshot.Network]
    /// Höchstens so viele Reihen. Was nicht hineinpasst, steht als Zahl am Ende.
    let lines: Int
    let strings: HomeWidgetStrings
    let images: HomeWidgetImages

    private static let columns = 4

    private struct Line: Identifiable {
        let id: Int
        let networks: ArraySlice<HomeWidgetSnapshot.Network>
    }

    var body: some View {
        let places = lines * Self.columns
        let shown = networks.prefix(networks.count > places ? places - 1 : places)
        let hidden = networks.count - shown.count
        let rows = stride(from: 0, to: shown.count, by: Self.columns).map {
            Line(id: $0, networks: shown[$0..<min($0 + Self.columns, shown.count)])
        }
        // Vier passen so auch in das kleine Widget.
        Grid(horizontalSpacing: 5, verticalSpacing: 6) {
            ForEach(rows) { row in
                GridRow {
                    ForEach(row.networks, id: \.key) { network in
                        NetworkLogo(
                            image: images[network.logoSource], state: network.state,
                            label: "\(network.title): \(strings[network.state.text])"
                        )
                    }
                    if hidden > 0, row.id == rows.last?.id {
                        NetworksMore(count: hidden)
                    }
                }
            }
        }
    }
}

private struct NetworkLogo: View {
    let image: CGImage?
    let state: HomeWidgetSnapshot.Network.State
    let label: String

    @Environment(\.homeWidgetTheme) private var theme

    /// Größer lädt der Provider die Logos nicht.
    static let size = HomeWidgetImages.logoSize

    var body: some View {
        ZStack {
            if let image {
                HomeWidgetLogo(image: image, size: Self.size)
            } else {
                Image(systemName: "network")
                    .font(.footnote)
                    .frame(width: Self.size, height: Self.size)
                    .background(theme.fill(theme.color(.surface)), in: Circle())
                    .padding(1.5)
            }
        }
        .overlay {
            if state == .disconnected {
                Circle().strokeBorder(theme.color(.error), lineWidth: 2)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: state.symbol)
                // Fest wie das Logo.
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.color(state.color))
                .background(theme.ring, in: Circle())
                .offset(x: 4, y: 3)
                .widgetAccentable()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

private struct NetworksMore: View {
    let count: Int

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Text(verbatim: "+\(count)")
            .font(.caption)
            .foregroundStyle(theme.color(.onSurfaceVariant))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(height: NetworkLogo.size)
    }
}

/// Damit Netze, die ein Handy brauchen, nicht einschlafen.
private struct NetworksReminder: View {
    let reminder: HomeWidgetSnapshot.Reminder
    let now: Date

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        let time = Date(milliseconds: reminder.time)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "bell.fill")
                .foregroundStyle(theme.color(time < now ? .warning : .primary))
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 0) {
                Text(reminder.title)
                    .lineLimit(2)
                HomeWidgetSizedTime(
                    time: time, now: now, isPlanned: true, alignment: .leading
                )
            }
        }
        .font(.caption)
        .minimumScaleFactor(0.8)
        .homeWidgetAccessibility(
            names: [], details: [reminder.title],
            value: HomeWidgetTime.text(time, now: now, isPlanned: true)
        )
    }
}
