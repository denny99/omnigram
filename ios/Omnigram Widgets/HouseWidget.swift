//
//  HouseWidget.swift
//  Omnigram Widgets
//
//  Messenger: „Zuhause“: Strom, Licht, Offenes, Heizung und die letzte Meldung.
//

import SwiftUI
import WidgetKit

struct HouseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(
            kind: "House",
            provider: HomeWidgetProvider(refreshing: .home) { _, _ in [] }
        ) { entry in
            HomeWidgetFrame(entry: entry) { snapshot in
                HouseContent(snapshot: snapshot, now: entry.date)
            }
        }
        .configurationDisplayName("Home")
        .description("Solar power, battery, lights, and the latest notice.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular])
    }
}

private struct HouseContent: View {
    let snapshot: HomeWidgetSnapshot
    let now: Date

    @Environment(\.widgetFamily) private var family
    @Environment(\.locale) private var locale

    var body: some View {
        let strings = snapshot.strings
        let home = snapshot.home
        let nothing = HomeWidgetMessage(text: Text(strings[.homeNothing]), systemImage: "house")
        Group {
            if snapshot.privacy == .counts {
                HomeWidgetHidden(strings: strings)
            } else if family == .accessoryCircular {
                if let percent = home?.status?.batteryPercent {
                    HouseBattery(percent: percent, label: strings[.homeBattery])
                } else {
                    nothing
                }
            } else if let home, home.status != nil || home.notice != nil {
                HouseBoard(
                    home: home, values: home.status?.values(strings, locale: locale) ?? [],
                    // Nicht `status.updatedAt`: Das ist die letzte Änderung, und
                    // ein ruhiges Haus ist nicht veraltet.
                    checkedAt: home.checkedAt ?? snapshot.generatedAt, strings: strings, now: now
                )
            } else {
                nothing
            }
        }
        .widgetURL(home?.url ?? HomeWidgetLink.chats)
    }
}

private struct HouseBoard: View {
    let home: HomeWidgetSnapshot.Home
    let values: [HomeWidgetHouseValue]
    let checkedAt: Int
    let strings: HomeWidgetStrings
    let now: Date

    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                HomeWidgetHeader(title: strings[.home])
                if family != .systemSmall, !values.isEmpty {
                    HomeWidgetUpdated(time: checkedAt, strings: strings, now: now)
                }
            }
            if !values.isEmpty {
                HouseValues(values: values, url: home.url)
            }
            if let notice = home.notice, values.isEmpty || family != .systemSmall {
                HouseNotice(
                    // Ohne Text darf man ihn nicht zeigen, nur dass etwas kam.
                    text: notice.text ?? strings[.noPreview],
                    time: Date(milliseconds: notice.time), url: notice.url ?? home.url,
                    isAlone: values.isEmpty, now: now
                )
            }
        }
    }
}

extension HomeWidgetHouseValue {
    fileprivate var symbol: String {
        switch id {
        case .pv: "sun.max.fill"
        case .battery: "minus.plus.batteryblock.fill"
        case .lights: "lightbulb.fill"
        case .covers: "window.vertical.open"
        case .climate: "thermometer.medium"
        case .exposed: "globe"
        }
    }

    fileprivate var isClimate: Bool {
        if case .climate = id { true } else { false }
    }
}

/// Groß untereinander mit Namen, mittel zu zweit nebeneinander, klein ohne die
/// Heizung: Zimmer, Ist und Soll passen dort nicht in eine Zeile.
private struct HouseValues: View {
    let values: [HomeWidgetHouseValue]
    let url: URL

    @Environment(\.widgetFamily) private var family

    private struct Line: Identifiable {
        let values: [HomeWidgetHouseValue]
        var id: HomeWidgetHouseValue.Kind { values[0].id }
    }

    var body: some View {
        HomeWidgetRows(items: lines, url: { _ in url }) { line in
            HStack(spacing: 16) {
                ForEach(line.values) { value in
                    HouseValue(value: value, showsNames: family == .systemLarge)
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var lines: [Line] {
        if family == .systemLarge { return values.map { Line(values: [$0]) } }
        let short = values.filter { !$0.isClimate }
        if family == .systemSmall { return short.map { Line(values: [$0]) } }
        return stride(from: 0, to: short.count, by: 2).map {
            Line(values: Array(short[$0..<min($0 + 2, short.count)]))
        } + values.filter(\.isClimate).map { Line(values: [$0]) }
    }
}

private struct HouseValue: View {
    let value: HomeWidgetHouseValue
    let showsNames: Bool

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.locale) private var locale

    var body: some View {
        let names = value.names.formatted(.list(type: .and, width: .narrow).locale(locale))
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: value.symbol)
                .font(.footnote)
                .foregroundStyle(theme.color(.primary))
                .widgetAccentable()
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(value.label)
                    .font(.footnote)
                    .foregroundStyle(theme.color(.onSurfaceVariant))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if showsNames, !names.isEmpty {
                    Text(names)
                        .font(.footnote)
                        .foregroundStyle(theme.color(.onSurface))
                        .lineLimit(2)
                        .privacySensitive()
                }
            }
            Spacer(minLength: 0)
            Text(value.value)
                .font(.subheadline)
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(theme.color(.onSurface))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)
                .privacySensitive()
        }
        .homeWidgetAccessibility(
            names: ["\(value.label): \(value.value)"] + value.names, details: []
        )
    }
}

/// Die letzte Meldung aus dem Chat „Server“, ohne Hauswerte groß.
private struct HouseNotice: View {
    let text: String
    let time: Date
    let url: URL
    let isAlone: Bool
    let now: Date

    @Environment(\.homeWidgetTheme) private var theme
    @Environment(\.widgetFamily) private var family

    var body: some View {
        HomeWidgetTileLink(url: url) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "bell.fill")
                    .foregroundStyle(theme.color(.primary))
                    .widgetAccentable()
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text)
                        .foregroundStyle(theme.color(.onSurface))
                        .lineLimit(isAlone ? 4 : family == .systemLarge ? 2 : 1)
                        .privacySensitive()
                    if isAlone {
                        HomeWidgetTime(time: time, now: now)
                    }
                }
                Spacer(minLength: 0)
                if !isAlone {
                    HomeWidgetSizedTime(time: time, now: now)
                }
            }
            .font(.footnote)
            .frame(maxHeight: isAlone ? .infinity : nil)
            .contentShape(Rectangle())
            .homeWidgetAccessibility(
                names: [text], details: [], value: HomeWidgetTime.text(time, now: now)
            )
        }
    }
}

/// Ladestand des Speichers auf dem Sperrbildschirm.
private struct HouseBattery: View {
    let percent: Double
    let label: String

    @Environment(\.locale) private var locale

    var body: some View {
        Gauge(value: min(max(percent, 0), 100), in: 0...100) {
            Image(systemName: "bolt.house.fill")
        } currentValueLabel: {
            Text(percent, format: .number.precision(.fractionLength(0)))
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
        .privacySensitive()
        .homeWidgetAccessibility(
            names: ["\(label): \(HomeWidgetSnapshot.Home.Status.percent(percent, locale))"],
            details: []
        )
    }
}
