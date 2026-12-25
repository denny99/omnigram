//
//  TableActivityState.swift
//  Omnigram Widgets
//
//  Messenger: Was die Live Activity „Spieltisch“ zeigt und wann sie kommt und
//  geht. Gestartet, geändert und beendet wird sie nur in der App
//  (TableActivities.swift), gespeist allein aus `table` im Snapshot.
//
//  Gehört auch zur App und per Symlink zum Swift-Paket
//  ios/NotificationServiceTests, daher nur Foundation.
//

import Foundation

/// Alles, was die Live Activity zeichnet, mit fertigen Texten. ActivityKit nimmt
/// höchstens 4 KB, deshalb ist jeder Text gekürzt.
struct TableActivityState: Codable, Hashable {

    struct Line: Codable, Hashable {
        let activity: HomeWidgetSnapshot.Table.Activity
        let text: String
    }

    struct Hero: Codable, Hashable {
        let name: String
        let value: HomeWidgetSnapshot.Table.Value?
    }

    static let maxHeroes = 4

    let title: String
    let url: URL
    /// Das Wichtigste zuerst, höchstens zwei.
    let lines: [Line]
    let heroes: [Hero]
    let colors: HomeWidgetColors

    /// `nil`, wenn es keinen Tisch gibt oder man ihn nicht zeigen darf.
    init?(_ snapshot: HomeWidgetSnapshot) {
        guard snapshot.state == .ready, snapshot.privacy != .counts, let table = snapshot.table
        else { return nil }
        let strings = snapshot.strings
        title = table.title.clipped(90)
        url = table.url.absoluteString.utf8.count <= 800 ? table.url : HomeWidgetLink.chats
        lines = table.activities(strings).prefix(2).map { activity in
            Line(activity: activity.clipped, text: activity.line(strings).clipped(160))
        }
        // Wem es schlecht geht, darf nicht fehlen; die Reihenfolge bleibt aber
        // die des Tisches, sonst sprängen die Namen.
        let party = table.heroes.filter { !$0.foe }.enumerated()
        let chosen = (party.filter(\.element.isLow) + party.filter { !$0.element.isLow })
            .prefix(Self.maxHeroes)
            .sorted { $0.offset < $1.offset }
        heroes = chosen.map { Hero(name: $0.element.name.clipped(60), value: $0.element.life?.clipped) }
        colors = snapshot.colors
    }
}

extension HomeWidgetSnapshot.Table.Activity {
    fileprivate var clipped: Self {
        switch self {
        case .paused: .paused
        case .turn(let who, let ask): .turn(who: who.clipped(60), ask: ask?.clipped(60))
        case .busy(let text): .busy(text.clipped(90))
        }
    }
}

extension HomeWidgetSnapshot.Table.Value {
    fileprivate var clipped: Self {
        Self(label: label.clipped(24), value: value.clipped(24), low: low)
    }
}

extension String {
    /// Höchstens `bytes` Bytes, nie mitten in einem Zeichen.
    fileprivate func clipped(_ bytes: Int) -> String {
        guard utf8.count > bytes else { return self }
        var text = self
        while text.utf8.count > bytes - 3 { text.removeLast() }
        return text + "…"
    }
}

// MARK: - Kommen und Gehen

/// Was ActivityKit von der Live Activity noch weiß.
enum TableActivityPresence {
    case none
    case running
    /// Vom System beendet (nach acht Stunden), auf dem Sperrbildschirm aber
    /// noch zu sehen.
    case ended
}

enum TableActivityStep: Equatable {
    case nothing
    /// Starten oder ändern; ab `staleAt` gedämpft.
    case show(TableActivityState, staleAt: Date)
    case end
}

/// Was sich die App zwischen zwei Läufen merkt, und die Regeln dazu.
struct TableActivityMemory: Codable, Equatable {

    /// So lange nach der letzten Nachricht am Tisch gilt der Stand als frisch;
    /// nur dann beginnt eine Live Activity.
    static let freshFor: TimeInterval = 15 * 60
    /// So lange ohne Nachricht, dann ist Schluss.
    static let endsAfter: TimeInterval = 60 * 60
    /// Ruht der Tisch so lange, beginnt ein neuer Spielabend.
    static let eveningGap: TimeInterval = 3 * 60 * 60

    /// Letzte bekannte Nachricht am Tisch, in Millisekunden.
    private(set) var lastPlayed = 0
    /// Von der App gestartet und nicht von ihr beendet. Fehlt die Live Activity
    /// trotzdem, hat der Nutzer sie weggewischt, auch wenn die App dabei nicht
    /// lief.
    private(set) var isRunning = false
    /// Weggewischt: an diesem Abend nicht noch einmal.
    private(set) var isDismissed = false

    /// Der nächste Schritt. Klappt das Starten nicht, muss `failed()` folgen.
    mutating func step(
        _ snapshot: HomeWidgetSnapshot, presence: TableActivityPresence, isAllowed: Bool,
        isForeground: Bool, now: Date
    ) -> TableActivityStep {
        switch presence {
        case .running:
            isRunning = true
            isDismissed = false
        case .ended:
            isRunning = false
        case .none:
            // Schaltet der Nutzer Live Activities ab, verschwindet sie ebenfalls.
            if isRunning, isAllowed { isDismissed = true }
            isRunning = false
        }

        guard let state = TableActivityState(snapshot), let played = snapshot.table?.updatedAt
        else { return end(presence) }
        if Double(played - lastPlayed) / 1000 >= Self.eveningGap { isDismissed = false }
        lastPlayed = max(lastPlayed, played)

        let playedAt = Date(timeIntervalSince1970: Double(played) / 1000)
        let idle = now.timeIntervalSince(playedAt)
        guard isAllowed, idle < Self.endsAfter else { return end(presence) }
        if presence != .running {
            guard isForeground, !isDismissed, idle <= Self.freshFor else { return .nothing }
            isRunning = true
        }
        return .show(state, staleAt: playedAt.addingTimeInterval(Self.freshFor))
    }

    mutating func failed() { isRunning = false }

    private mutating func end(_ presence: TableActivityPresence) -> TableActivityStep {
        isRunning = false
        return presence == .none ? .nothing : .end
    }
}
