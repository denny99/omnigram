//
//  HomeWidgetTable.swift
//  Omnigram Widgets
//
//  Messenger: Was am Spieltisch passiert, für das Widget und die Live Activity.
//
//  Gehört auch zur App (TableActivities.swift, ab iOS 15) und per Symlink zum
//  Swift-Paket ios/NotificationServiceTests, daher nur Foundation.
//

import Foundation

extension HomeWidgetSnapshot.Table {

    enum Activity: Codable, Hashable {
        case paused
        case turn(who: String, ask: String?)
        case busy(String)

        var isTurn: Bool {
            if case .turn = self { true } else { false }
        }

        func text(_ strings: HomeWidgetStrings) -> String {
            switch self {
            case .paused: strings[.tablePaused]
            case .turn(let who, _):
                strings[.turn].replacingOccurrences(of: "{name}", with: who)
            case .busy(let text): text
            }
        }

        /// „Brór ist dran · Wahrnehmung“
        func line(_ strings: HomeWidgetStrings) -> String {
            guard case .turn(let who, let ask?) = self else { return text(strings) }
            let turn = Activity.turn(who: Self.shortened(who), ask: nil).text(strings)
            return "\(turn) · \(ask)"
        }

        /// „Bartholomäus der Schweigsame“ → „Bartholomäus“: Was verlangt wird,
        /// ist wichtiger als der ganze Name.
        private static func shortened(_ name: String) -> String {
            guard name.count > 16 else { return name }
            let first = name.split(separator: " ").first.map(String.init) ?? name
            return first.count > 16 ? first.prefix(15) + "…" : first
        }
    }

    /// Was am Tisch passiert, das Wichtigste zuerst. Die Pause verdeckt auch in
    /// der App alles andere.
    func activities(_ strings: HomeWidgetStrings) -> [Activity] {
        if paused { return [.paused] }
        return [
            spotlight.map { .turn(who: $0.who, ask: $0.ask.flatMap { $0.isEmpty ? nil : $0 }) },
            doing.flatMap(strings.doing).map { .busy($0) },
        ].compactMap { $0 }
    }
}

extension HomeWidgetSnapshot.Table {

    /// Das Wichtigste einer Runde in einer Zeile.
    enum Headline: Equatable {
        /// Ein Angebot wartet; der Text dazu ist `strings.offer`.
        case offer
        case activity(Activity)
        case line(String)
        case scene(String)

        func text(_ strings: HomeWidgetStrings) -> String {
            switch self {
            case .offer: strings[.offer]
            case .activity(let activity): activity.line(strings)
            case .line(let text), .scene(let text): text
            }
        }
    }

    /// `nil`, wenn es nichts zu sagen gibt oder der Text nicht gezeigt werden
    /// darf.
    func headline(_ strings: HomeWidgetStrings) -> Headline? {
        if offer != nil { return .offer }
        if let activity = activities(strings).first { return .activity(activity) }
        return line.map { .line($0) } ?? scene.map { .scene($0) }
    }
}

extension HomeWidgetSnapshot.Table.Hero {
    var isLow: Bool { values.contains(where: \.low) }

    /// Der Lebenswert, sonst der erste Wert. `low` gibt es nur beim Leben.
    var life: HomeWidgetSnapshot.Table.Value? {
        values.first(where: \.low) ?? values.first(where: \.isLife) ?? values.first
    }
}

extension HomeWidgetSnapshot.Table.Value {
    /// Wie `StatusEntry.lifeLabels` in lib/presentation/presentation_events.dart.
    private static let lifeLabels: Set = ["tp", "hp", "lp", "leben", "ausdauer", "health"]

    fileprivate var isLife: Bool {
        Self.lifeLabels.contains(label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}
