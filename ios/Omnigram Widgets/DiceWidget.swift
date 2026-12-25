//
//  DiceWidget.swift
//  Omnigram Widgets
//
//  Messenger: Würfeln auf dem Homescreen, auch ohne Anmeldung.
//

import AppIntents
import SwiftUI
import WidgetKit

struct DiceWidget: Widget {
    static let kind = "Dice"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: Self.kind, intent: DiceConfiguration.self, provider: DiceProvider()
        ) { entry in
            HomeWidgetFrame(entry: entry.base, needsAccount: false) { snapshot in
                DiceContent(kind: entry.kind, roll: entry.roll, strings: snapshot.strings)
            }
        }
        .configurationDisplayName("Dice")
        .description("Roll a die without opening the app.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// Die Rohwerte stehen in der Einstellung jedes Widgets und bleiben deshalb.
enum DiceKind: String, AppEnum {
    case d4 = "d4"
    case d6 = "d6"
    case d8 = "d8"
    case d10 = "d10"
    case d12 = "d12"
    case d20 = "d20"
    case d100 = "d100"

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Die")
    static let caseDisplayRepresentations: [DiceKind: DisplayRepresentation] = [
        .d4: "d4",
        .d6: "d6",
        .d8: "d8",
        .d10: "d10",
        .d12: "d12",
        .d20: "d20",
        .d100: "d100",
    ]

    fileprivate var name: LocalizedStringKey { LocalizedStringKey(rawValue) }

    fileprivate var die: HomeWidgetDie {
        switch self {
        case .d4: HomeWidgetDie(sides: 4)
        case .d6: HomeWidgetDie(sides: 6)
        case .d8: HomeWidgetDie(sides: 8)
        case .d10: HomeWidgetDie(sides: 10)
        case .d12: HomeWidgetDie(sides: 12)
        case .d20: HomeWidgetDie(sides: 20)
        case .d100: HomeWidgetDie(sides: 100)
        }
    }

    /// Umriss des Würfels von vorn.
    fileprivate var symbol: String {
        switch self {
        case .d4: "triangle.fill"
        case .d6: "square.fill"
        case .d8: "diamond.fill"
        case .d10: "rhombus.fill"
        case .d12: "pentagon.fill"
        case .d20: "hexagon.fill"
        case .d100: "circle.fill"
        }
    }
}

struct DiceConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Dice"
    static let description = IntentDescription("Choose which die to roll.")

    @Parameter(title: "Die", default: .d20) var kind: DiceKind
}

/// Läuft in der Extension, die App bleibt zu.
struct RollDiceIntent: AppIntent {
    static let title: LocalizedStringResource = "Roll"
    /// Nur für den Knopf: In Kurzbefehlen gäbe es kein Ergebnis zu sehen.
    static let isDiscoverable = false

    @Parameter(title: "Die") var kind: DiceKind

    init() {}

    init(kind: DiceKind) {
        self.kind = kind
    }

    func perform() async throws -> some IntentResult {
        HomeWidgetDiceStore().roll(kind.die)
        return .result()
    }
}

struct DiceEntry: TimelineEntry {
    let base: HomeWidgetEntry
    let kind: DiceKind
    let roll: HomeWidgetRoll?

    var date: Date { base.date }
}

private struct DiceProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> DiceEntry {
        DiceEntry(base: HomeWidgetEntry(date: .now, snapshot: nil), kind: .d20, roll: nil)
    }

    func snapshot(for configuration: DiceConfiguration, in context: Context) async -> DiceEntry {
        DiceEntry(
            base: .load(in: context) { _, _ in [] }, kind: configuration.kind,
            roll: HomeWidgetDiceStore().last(configuration.kind.die)
        )
    }

    func timeline(
        for configuration: DiceConfiguration, in context: Context
    ) async -> Timeline<DiceEntry> {
        let entry = await snapshot(for: configuration, in: context)
        // Nach einem Wurf lädt das System von selbst neu. Die Zeit braucht es
        // nur, falls der Snapshot noch gesperrt war.
        return Timeline(
            entries: [entry],
            policy: entry.base.snapshot == nil ? .after(entry.base.nextReload()) : .never
        )
    }
}

private struct DiceContent: View {
    let kind: DiceKind
    let roll: HomeWidgetRoll?
    let strings: HomeWidgetStrings

    @Environment(\.widgetFamily) private var family

    var body: some View {
        // Vor dem ersten Start der App gibt es noch keine Texte von ihr.
        let title = strings[.roll].isEmpty ? Text("Roll") : Text(strings[.roll])
        // Der ganze Inhalt würfelt, daneben zu tippen öffnete die App.
        Button(intent: RollDiceIntent(kind: kind)) {
            if family == .systemSmall {
                VStack(spacing: 6) {
                    HomeWidgetHeader(title: Text(kind.name))
                    DiceFace(kind: kind, roll: roll)
                    DiceButtonLabel(title: title)
                }
            } else {
                HStack(spacing: 20) {
                    DiceFace(kind: kind, roll: roll)
                    VStack(alignment: .leading) {
                        HomeWidgetHeader(title: Text(kind.name))
                        Spacer(minLength: 0)
                        DiceButtonLabel(title: title)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(title) \(Text(kind.name))"))
        .accessibilityValue(spokenRoll)
    }

    private var spokenRoll: Text {
        guard let roll else { return Text(verbatim: "") }
        return switch kind.die.outcome(roll.value) {
        case .normal: Text(roll.value, format: .number)
        case .highest: Text("\(roll.value), highest number")
        case .lowest: Text("\(roll.value), lowest number")
        }
    }
}

private struct DiceButtonLabel: View {
    let title: Text

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "dice.fill")
            title
        }
        .font(.subheadline)
        .fontWeight(.semibold)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(theme.onFill(theme.color(.onPrimary)))
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .background(theme.fill(theme.color(.primary)), in: Capsule())
        .widgetAccentable()
    }
}

/// Der Würfel mit der letzten Zahl.
private struct DiceFace: View {
    let kind: DiceKind
    let roll: HomeWidgetRoll?

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        let outcome = roll.map { kind.die.outcome($0.value) } ?? .normal
        let (fill, text) = roles(outcome)
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Image(systemName: kind.symbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(theme.fill(theme.color(fill)))
                    // Eine ganze Drehung je Wurf: So sieht man auch, dass
                    // zweimal dieselbe Zahl gefallen ist.
                    .rotationEffect(.degrees(Double(roll?.count ?? 0) * 360))
                VStack(spacing: 0) {
                    Text(verbatim: roll.map { "\($0.value)" } ?? "–")
                        .font(.system(size: side * 0.4, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(roll?.value ?? 0)))
                        .invalidatableContent()
                    // Getönt gibt es keine Farben, die etwas hervorheben.
                    if outcome != .normal {
                        Image(systemName: outcome == .highest ? "star.fill" : "xmark")
                            .font(.system(size: side * 0.12, weight: .bold))
                    }
                }
                .foregroundStyle(theme.onFill(theme.color(text)))
                // Im Dreieck ist oben kein Platz.
                .offset(y: kind == .d4 ? side * 0.12 : 0)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func roles(
        _ outcome: HomeWidgetDie.Outcome
    ) -> (HomeWidgetColors.Role, HomeWidgetColors.Role) {
        switch outcome {
        case .normal: (.primaryContainer, .onPrimaryContainer)
        case .highest: (.success, .background)
        case .lowest: (.error, .onError)
        }
    }
}
