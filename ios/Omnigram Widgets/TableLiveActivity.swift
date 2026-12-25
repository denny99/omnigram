//
//  TableLiveActivity.swift
//  Omnigram Widgets
//
//  Messenger: Der Spielabend auf dem Sperrbildschirm und in der Dynamic Island.
//  Ändern kann sie nur die laufende App; ruht sie, wird der Stand gedämpft.
//

import ActivityKit
import SwiftUI
import WidgetKit

struct TableLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TableActivityAttributes.self) { context in
            TableLockScreen(state: context.state, isStale: context.isStale)
                .widgetURL(context.state.url)
        } dynamicIsland: { context in
            let state = context.state
            let theme = HomeWidgetTheme.island(state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    // Neben der Kamera, wenn der Name passt: Das spart die
                    // Zeile, die unten für den Abstand zur Rundung fehlt.
                    TableLiveHeader(title: state.title)
                        .dynamicIsland(verticalPlacement: .belowIfTooWide)
                        .islandStyle(theme)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    // Höchstens 160 Punkte, davon gehen oben 37 an die
                    // Kamera: Für eine zweite Zeile ist kein Platz.
                    TableLiveBoard(state: state, isStale: context.isStale, maxLines: 1)
                        // Sonst schneidet die runde Ecke die Werte an.
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                        .islandStyle(theme)
                }
            } compactLeading: {
                Image(systemName: "dice.fill")
                    .foregroundStyle(theme.color(.primary))
                    .accessibilityHidden(true)
            } compactTrailing: {
                TableLiveGlance(state: state, isStale: context.isStale, showsName: true)
                    .islandStyle(theme)
            } minimal: {
                TableLiveGlance(state: state, isStale: context.isStale, showsName: false)
                    .islandStyle(theme)
            }
            .keylineTint(theme.color(.primary))
            .widgetURL(state.url)
        }
    }
}

extension HomeWidgetTheme {
    /// Die Dynamic Island ist immer schwarz.
    fileprivate static func island(_ state: TableActivityState) -> HomeWidgetTheme {
        HomeWidgetTheme(colors: state.colors, isDark: true)
    }
}

extension View {
    /// Farben und Schriftgrenze für jeden Teil der Insel; keiner erbt sie vom
    /// anderen. Größer reicht die Höhe nicht, dann fehlten die Werte ganz.
    fileprivate func islandStyle(_ theme: HomeWidgetTheme) -> some View {
        environment(\.homeWidgetTheme, theme)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

private struct TableLockScreen: View {
    let state: TableActivityState
    let isStale: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = HomeWidgetTheme(colors: state.colors, isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 6) {
            TableLiveHeader(title: state.title)
            TableLiveBoard(state: state, isStale: isStale)
        }
        .padding(14)
        .foregroundStyle(theme.color(.onSurface))
        .environment(\.homeWidgetTheme, theme)
        .activityBackgroundTint(theme.color(.background))
        .activitySystemActionForegroundColor(theme.color(.onSurface))
        // Höher als 160 Punkte schneidet das System ab.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

private struct TableLiveHeader: View {
    let title: String

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "dice.fill")
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .privacySensitive()
        }
        .foregroundStyle(theme.color(.primary))
    }
}

/// Wer dran ist, was die Spielleitung tut, darunter die Helden nebeneinander.
private struct TableLiveBoard: View {
    let state: TableActivityState
    let isStale: Bool
    var maxLines = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Je Art höchstens eine Zeile.
            ForEach(state.lines.prefix(maxLines), id: \.activity.symbol) { line in
                TableActivity(activity: line.activity, line: line.text)
            }
            if !state.heroes.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ForEach(state.heroes, id: \.name) { TableLiveHero(hero: $0) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isStale ? 0.5 : 1)
    }
}

private struct TableLiveHero: View {
    let hero: TableActivityState.Hero

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hero.name)
                .font(.caption)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .privacySensitive()
            if let value = hero.value { TableValue(value: value) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .homeWidgetAccessibility(
            names: [
                hero.name, hero.value?.low == true ? String(localized: "Low health") : nil,
                hero.value.map { "\($0.label) \($0.value)" },
            ], details: []
        )
    }
}

/// Für die kleinen Formen der Dynamic Island: der Name, wenn jemand dran ist,
/// sonst nur das Zeichen.
private struct TableLiveGlance: View {
    let state: TableActivityState
    let isStale: Bool
    let showsName: Bool

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        let line = state.lines.first
        Group {
            if showsName, case .turn(let who, _) = line?.activity {
                Text(who)
                    .font(.caption)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: 72)
                    .privacySensitive()
            } else {
                Image(systemName: line?.activity.symbol ?? "dice.fill")
            }
        }
        .foregroundStyle(theme.color(line?.activity == .paused ? .warning : .primary))
        .opacity(isStale ? 0.5 : 1)
        .homeWidgetAccessibility(names: [state.title, line?.text], details: [])
    }
}
