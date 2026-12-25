//
//  HomeWidgetSections.swift
//  Omnigram Widgets
//
//  Messenger: Was „Wer ist da“, „Netze“, „Spieltisch“ und „Zuhause“ aus ihrem
//  Abschnitt zeigen: Reihenfolge, Auswahl und Zahlen in der Sprache der App.
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher nur
//  Foundation.
//

import Foundation

// MARK: - Stand

extension HomeWidgetStrings {
    /// „Stand 14:05“, an einem anderen Tag mit Datum: Ist das Token abgelaufen,
    /// lädt nur noch die App nach.
    func updated(
        _ time: Int, now: Date, locale: Locale, calendar: Calendar = .current
    ) -> String {
        let date = Date(timeIntervalSince1970: Double(time) / 1000)
        var format = Date.FormatStyle(
            locale: locale, calendar: calendar, timeZone: calendar.timeZone
        ).hour().minute()
        if !calendar.isDate(date, inSameDayAs: now) {
            format = format.day().month(.abbreviated)
        }
        return self[.updated].replacing("{time}", with: date.formatted(format))
    }
}

// MARK: - Wer ist da

extension HomeWidgetSnapshot.Gaming {

    enum Presence {
        case playing(Friend, game: String)
        case talking(Voice)
    }

    /// Wer gerade spielt, darunter die Kanäle, in denen jemand ist.
    var present: [Presence] {
        friends.compactMap { friend in friend.game.map { .playing(friend, game: $0) } }
            + voice.filter { !$0.people.isEmpty }.map { .talking($0) }
    }
}

extension HomeWidgetSnapshot.Gaming.Presence: Identifiable {
    var id: String {
        switch self {
        case .playing(let friend, _): "\(friend.client)|\(friend.roomId)"
        case .talking(let voice): "\(voice.client)|\(voice.roomId)"
        }
    }

    /// Ziel beim Antippen. Kanäle öffnen den Chat mit dem Knopf zum Beitreten:
    /// Ein `Link` im Widget öffnet immer Omnigram, nie TeamSpeak, und mit
    /// `ts3server://` kann die App nichts anfangen.
    var url: URL {
        switch self {
        case .playing(let friend, _): friend.url
        case .talking(let voice): voice.url
        }
    }
}

// MARK: - Netze

extension HomeWidgetSnapshot.Network {
    /// Ein Netz kann es in zwei Konten geben.
    var key: String { "\(client)|\(id)" }
}

extension [HomeWidgetSnapshot.Network] {

    /// Getrennte zuerst, dann unklare, sonst in der Reihenfolge der App.
    var byUrgency: [HomeWidgetSnapshot.Network] {
        [.disconnected, .unknown, .connected].flatMap { state in filter { $0.state == state } }
    }

    /// Der schlechteste Zustand und wer ihn hat.
    var summary: (state: HomeWidgetSnapshot.Network.State, titles: [String])? {
        guard let state = byUrgency.first?.state else { return nil }
        var seen = Set<String>()
        return (state, filter { $0.state == state && seen.insert($0.title).inserted }.map(\.title))
    }

    /// Die älteste Abfrage der Netze, die sich abfragen lassen. Von den anderen
    /// kennt man nur, was die App zuletzt gesehen hat.
    var checkedAt: Int? {
        filter { $0.slug != nil }.compactMap(\.checkedAt).min()
    }
}

// MARK: - Spieltisch

extension HomeWidgetSnapshot.Table {

    enum Activity: Hashable {
        case paused
        case turn(who: String, ask: String?)
        case busy(String)

        func text(_ strings: HomeWidgetStrings) -> String {
            switch self {
            case .paused: strings[.tablePaused]
            case .turn(let who, _): strings[.turn].replacing("{name}", with: who)
            case .busy(let text): text
            }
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

extension HomeWidgetSnapshot.Table.Hero {
    var isLow: Bool { values.contains(where: \.low) }
}

// MARK: - Zuhause

/// Ein Wert des Hauses als Zeile.
struct HomeWidgetHouseValue: Identifiable {

    enum Kind: Hashable {
        case pv, battery, lights, covers, climate(Int), exposed
    }

    let id: Kind
    let label: String
    let value: String
    /// Was hinter einer Zahl steht, wo Platz ist.
    var names: [String] = []
}

extension HomeWidgetSnapshot.Home.Status {

    /// Was es nicht gibt, fehlt. „Lichter an: 0“ ist dagegen eine Auskunft.
    func values(_ strings: HomeWidgetStrings, locale: Locale) -> [HomeWidgetHouseValue] {
        func count(
            _ id: HomeWidgetHouseValue.Kind, _ label: HomeWidgetStrings.Key, _ names: [String]
        ) -> HomeWidgetHouseValue {
            HomeWidgetHouseValue(
                id: id, label: strings[label],
                value: names.count.formatted(.number.locale(locale)), names: names
            )
        }
        var values: [HomeWidgetHouseValue] = []
        if let pvWatts {
            values.append(
                .init(id: .pv, label: strings[.homePv], value: Self.power(pvWatts, locale))
            )
        }
        if let batteryPercent {
            values.append(
                .init(
                    id: .battery, label: strings[.homeBattery],
                    value: Self.percent(batteryPercent, locale)
                )
            )
        }
        values.append(count(.lights, .homeLights, lightsOn))
        if !coversOpen.isEmpty { values.append(count(.covers, .homeCovers, coversOpen)) }
        for (index, room) in climate.enumerated() {
            guard let value = room.temperatures(locale) else { continue }
            values.append(.init(id: .climate(index), label: room.name, value: value))
        }
        if !exposed.isEmpty { values.append(count(.exposed, .homeExposed, exposed)) }
        return values
    }

    /// „850 W“, ab 1000 „3,2 kW“.
    static func power(_ watts: Double, _ locale: Locale) -> String {
        let watts = watts.rounded()
        let isLarge = abs(watts) >= 1000
        let power = Measurement(
            value: isLarge ? watts / 1000 : watts, unit: isLarge ? UnitPower.kilowatts : .watts
        )
        return power.formatted(
            .measurement(
                width: .abbreviated, usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(isLarge ? 1 : 0))
            )
            .locale(locale)
        )
    }

    static func percent(_ value: Double, _ locale: Locale) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}

extension HomeWidgetSnapshot.Home.Climate {
    /// „21,5 / 22 °C“, Ist und Soll. `nil`, wenn der Ist-Wert fehlt: Der andere
    /// sähe allein aus, als wäre er gemessen.
    func temperatures(_ locale: Locale) -> String? {
        guard let current else { return nil }
        let number = FloatingPointFormatStyle<Double>.number
            .precision(.fractionLength(0...1)).locale(locale)
        func celsius(_ value: Double) -> String {
            Measurement(value: value, unit: UnitTemperature.celsius).formatted(
                .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: number)
                .locale(locale)
            )
        }
        guard let target else { return celsius(current) }
        return "\(current.formatted(number)) / \(celsius(target))"
    }
}
