//
//  HomeWidgetDice.swift
//  Omnigram Widgets
//
//  Messenger: Würfeln ohne App und Netz. Gemerkt wird nur der letzte Wurf je
//  Würfelart.
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher nur
//  Foundation.
//

import Foundation

struct HomeWidgetDie: Equatable {
    let sides: Int

    enum Outcome { case normal, highest, lowest }

    /// Nur beim W20 entscheidet die höchste und niedrigste Zahl mehr als die
    /// übrigen.
    func outcome(_ value: Int) -> Outcome {
        guard sides == 20 else { return .normal }
        return switch value {
        case sides: .highest
        case 1: .lowest
        default: .normal
        }
    }
}

struct HomeWidgetRoll: Equatable {
    let value: Int
    /// Zählt mit, damit man auch zweimal dieselbe Zahl als neuen Wurf erkennt.
    let count: Int
}

struct HomeWidgetDiceStore {
    /// Die der Extension: Die App braucht die Würfe nicht.
    var defaults = UserDefaults.standard

    func last(_ die: HomeWidgetDie) -> HomeWidgetRoll? {
        guard let saved = defaults.array(forKey: key(die)) as? [Int], saved.count == 2,
            1...die.sides ~= saved[0]
        else { return nil }
        return HomeWidgetRoll(value: saved[0], count: saved[1])
    }

    @discardableResult
    func roll(_ die: HomeWidgetDie) -> HomeWidgetRoll {
        let roll = HomeWidgetRoll(
            value: .random(in: 1...die.sides), count: (last(die)?.count ?? 0) + 1
        )
        defaults.set([roll.value, roll.count], forKey: key(die))
        return roll
    }

    private func key(_ die: HomeWidgetDie) -> String { "dice.d\(die.sides)" }
}
