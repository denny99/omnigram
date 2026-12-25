//
//  HomeWidgetReads.swift
//  Omnigram Widgets
//
//  Messenger: Was inzwischen auf einem anderen Gerät gelesen wurde
//  (docs/HOME_WIDGETS.md, „Gelesen“). Der Server meldet das nur der Zahl am
//  App-Symbol, deshalb fragt das Widget selbst nach seinen Mitteilungen.
//
//  Gehört wie HomeWidgetStore.swift auch zur App und zur Notification Service
//  Extension, dazu per Symlink zum Swift-Paket ios/NotificationServiceTests:
//  nur Foundation.
//

import Foundation

/// Bis wohin ein Raum gelesen ist.
struct HomeWidgetRead: Codable, Equatable {
    /// Zeit der neuesten Nachricht, die sicher gelesen ist.
    let upTo: Int
    /// Wann der Server das gesagt hat. Schreibt die App danach, gilt ihr Stand.
    let at: Int
}

/// `GET /_matrix/client/v3/notifications`. Absichtlich streng: Fiele ein
/// kaputter Eintrag still weg, hielte das Widget die Nachricht für gelesen.
struct HomeWidgetNotifications: Decodable {

    struct Entry: Decodable {
        struct Event: Decodable {
            let origin_server_ts: Int
        }

        let room_id: String
        /// Wann der Server die Nachricht bekam.
        let ts: Int
        let read: Bool
        let event: Event
    }

    /// Mehr als hundert ungelesene am Tag sind selten, 500 gibt Synapse höchstens.
    static let limit = 200
    /// Synapse wirft Einträge nach einem Tag weg, auch ungelesene. Danach heißt
    /// „fehlt“ nicht mehr „gelesen“; die Stunde gleicht Uhren aus.
    static let maxAge = 23 * 60 * 60 * 1000

    /// Neueste zuerst.
    let notifications: [Entry]

    /// Ab dieser Zeit steht jede ungelesene Nachricht in der Antwort.
    func complete(since now: Int) -> Int {
        let day = now - Self.maxAge
        guard notifications.count >= Self.limit, let oldest = notifications.map(\.ts).min()
        else { return day }
        return max(day, oldest)
    }
}

extension HomeWidgetSnapshot.Row {
    /// Zählt die Zeile sicher als ungelesener Chat? Ein Push erhöht auch den
    /// Zähler eines stummen Chats, den die App nicht mitzählt. Einen von Hand
    /// als ungelesen markierten stummen Chat zählt sie, das sieht man der Zeile
    /// aber nicht an.
    var countsAsUnread: Bool { unread > 0 && (!muted || mention) }
}

extension HomeWidgetSnapshot.Unread {

    /// Was über einen ungelesenen Raum bekannt ist.
    struct Room {
        /// Die neueste Nachricht im Snapshot; `nil`, wenn sie nichts belegt.
        var latest: Int?
        /// Zeiten der Nachträge danach.
        var pushes: [Int] = []
    }
}

extension HomeWidgetSnapshot {

    /// Was die Mitteilungen des Kontos `client` über seine ungelesenen Räume
    /// belegen: Eine Nachricht ist gelesen, wenn der Server sie nicht mehr als
    /// ungelesen führt, und mit ihr alles davor.
    func reads(
        in answer: HomeWidgetNotifications, client: String, now: Int
    ) -> [String: HomeWidgetRead] {
        let since = answer.complete(since: now)
        let oldestUnread = Dictionary(
            answer.notifications.filter { !$0.read }
                .map { ("\(client)|\($0.room_id)", $0.event.origin_server_ts) },
            uniquingKeysWith: min
        )
        return unread.known.reduce(into: [:]) { result, entry in
            let (key, room) = entry
            guard key.hasPrefix("\(client)|") else { return }
            let gone = ([room.latest].compactMap { $0 } + room.pushes).filter {
                $0 >= since && $0 < oldestUnread[key] ?? .max
            }
            if let upTo = gone.max() { result[key] = HomeWidgetRead(upTo: upTo, at: now) }
        }
    }

    /// Der Snapshot ohne das, was laut `news` gelesen ist.
    func applying(_ news: [String: HomeWidgetRead]) -> HomeWidgetSnapshot {
        guard state == .ready else { return self }
        var result = self
        /// Wie viele Nachrichten je Raum übrig sind; ein Raum fehlt, wenn
        /// nichts über ihn belegt ist.
        var left: [String: Int] = [:]
        for (key, read) in news where read.at > generatedAt {
            result.reads[key] = read
            guard let room = unread.known[key], room.latest ?? 0 <= read.upTo else { continue }
            let pushes = room.pushes.filter { $0 > read.upTo }
            left[key] = pushes.count
            result.unread.known[key] = pushes.isEmpty ? nil : .init(pushes: pushes)
            if pushes.isEmpty { result.unread.rooms.remove(key) }
        }
        guard !left.isEmpty else { return result }

        /// `nil`, solange ein ungelesener Raum der Zeile unklar ist.
        func remaining(_ row: Row) -> Int? {
            let rooms = row.roomIds.map { "\(row.client)|\($0)" }
                .filter { unread.known[$0] != nil }
            let counts = rooms.compactMap { left[$0] }
            guard row.unread > 0, !rooms.isEmpty, counts.count == rooms.count else { return nil }
            return min(row.unread, counts.reduce(0, +))
        }
        func updated(_ row: Row) -> Row {
            guard let count = remaining(row) else { return row }
            var row = row
            row.unread = count
            if count == 0 { row.mention = false }
            return row
        }

        var seen = Set<String>()
        let rows = (chats + people).filter { seen.insert($0.id).inserted }
        let done = rows.filter { remaining($0) == 0 }
        let listed = Set(rows.flatMap { row in row.roomIds.map { "\(row.client)|\($0)" } })
        let others = left.filter { $0.value == 0 && !listed.contains($0.key) }

        result.chats = chats.map(updated)
        result.people = people.map(updated)
        for index in tables.indices {
            guard let count = left["\(tables[index].client)|\(tables[index].roomId)"] else {
                continue
            }
            result.tables[index].unread = min(tables[index].unread, count)
        }
        for index in spaces.indices {
            let filter = "space:\(spaces[index].id)"
            let count = done.filter { $0.filters.contains(filter) }.count
            result.spaces[index].unread = max(0, spaces[index].unread - count)
        }
        if result.unread.known.isEmpty {
            result.unread.chats = 0
            result.unread.mentions = 0
        } else {
            let counted = done.filter(\.countsAsUnread).count + others.count
            result.unread.chats = max(0, unread.chats - counted)
            result.unread.mentions = max(0, unread.mentions - done.filter(\.mention).count)
        }
        return result
    }
}

// MARK: - Ablage

extension HomeWidgetStore {

    /// Sonst käme die alte Zahl zurück, sobald der Server einmal nicht
    /// antwortet. Die App löscht die Datei, wenn sie neu schreibt.
    private var readsFile: URL { directory.appendingPathComponent("reads.json") }

    func reads() -> [String: HomeWidgetRead] {
        (try? Data(contentsOf: readsFile))
            .flatMap { try? JSONDecoder().decode([String: HomeWidgetRead].self, from: $0) } ?? [:]
    }

    func save(_ reads: [String: HomeWidgetRead]) {
        guard let data = try? JSONEncoder().encode(reads) else { return }
        try? data.write(
            to: readsFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}
