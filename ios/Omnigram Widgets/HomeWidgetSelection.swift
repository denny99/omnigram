//
//  HomeWidgetSelection.swift
//  Omnigram Widgets
//
//  Messenger: Was ein Widget nach seiner Einstellung aus dem Snapshot zeigt:
//  Filter der Chatliste, gewählte Personen, Spaces und Spielrunden.
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher nur
//  Foundation.
//

import Foundation

extension HomeWidgetSnapshot.Filter {
    static let allId = "all"
    static let unreadId = "unread"
}

extension HomeWidgetSnapshot.Table {
    /// Auswahl „Alle Runden“.
    static let allId = "all"

    /// So lange nach der letzten Nachricht gilt ein Spielabend als laufend.
    private static let eveningLasts: TimeInterval = 60 * 60

    /// Bis dahin läuft hier ein Spielabend; `nil`: Es ist keiner.
    var playsUntil: Date? {
        guard kind == .stage, !heroes.isEmpty || spotlight != nil else { return nil }
        return Date(timeIntervalSince1970: Double(updatedAt) / 1000)
            .addingTimeInterval(Self.eveningLasts)
    }

    func isPlaying(_ now: Date) -> Bool { playsUntil.map { now <= $0 } ?? false }
}

extension HomeWidgetSnapshot.Row {
    /// Zählt die Zeile sicher als ungelesener Chat? Ein Push erhöht auch den
    /// Zähler eines stummen Chats, den die App nicht mitzählt. Einen von Hand
    /// als ungelesen markierten stummen Chat zählt sie, das sieht man der Zeile
    /// aber nicht an.
    var countsAsUnread: Bool { unread > 0 && (!muted || mention) }
}

extension HomeWidgetSnapshot {

    struct FilteredChats {
        /// `all`, wenn es den gewählten Filter nicht mehr gibt.
        let filter: String
        /// Name des Filters, bei `all` der des Widgets.
        let title: String
        let chats: [Row]
        /// Ungelesene Chats im Filter.
        let unread: Int
        /// Namen von Postfächern und Spaces, nicht die festen Filter.
        var isPrivate: Bool { filter.contains(":") }
        /// Sagt, warum die Liste leer ist.
        var emptyText: HomeWidgetStrings.Key {
            filter == Filter.unreadId ? .allRead : .noChats
        }
    }

    func chats(in filterId: String?) -> FilteredChats {
        guard let filter = filters.first(where: { $0.id == filterId }), filter.id != Filter.allId
        else {
            return FilteredChats(
                filter: Filter.allId, title: strings[.chats], chats: chats, unread: unread.chats
            )
        }
        if filter.id == Filter.unreadId {
            // Je Filter stehen nur die neuesten Chats im Snapshot, die Zahl der
            // App kennt alle.
            return FilteredChats(
                filter: filter.id, title: filter.title, chats: chats.filter { $0.unread > 0 },
                unread: unread.chats
            )
        }
        let rows = chats.filter { $0.filters.contains(filter.id) }
        let space = spaces.first { "space:\($0.id)" == filter.id }
        return FilteredChats(
            filter: filter.id, title: filter.title, chats: rows,
            unread: space.map(unread(in:)) ?? rows.count { $0.unread > 0 }
        )
    }

    /// Ungelesene Chats in einem Space, samt Nachträgen aus Pushes.
    func unread(in space: Space) -> Int { space.unread }

    /// Die gewählten Personen in der gewählten Reihenfolge, ohne Auswahl die
    /// ersten. Wer fehlt, wird nicht ersetzt. `people` ist begrenzt, deshalb
    /// zählt auch die Chatliste.
    func people(_ selection: [String], first count: Int) -> [Row] {
        guard !selection.isEmpty else { return Array(people.prefix(count)) }
        return selection.unique.prefix(count).compactMap { id in
            people.first { $0.id == id } ?? chats.first { $0.id == id }
        }
    }

    /// Ziel des Steuerelements „Chat mit …“.
    struct Shortcut: Equatable {
        /// `nil`: niemand gewählt, nicht mehr da, abgemeldet oder ausgeblendet.
        let name: String?
        let url: URL
    }

    func shortcut(to id: String?) -> Shortcut {
        guard let id, privacy != .counts, let person = people([id], first: 1).first
        else { return Shortcut(name: nil, url: HomeWidgetLink.chats) }
        return Shortcut(name: person.title, url: person.url)
    }

    /// Wie `people(_:first:)`.
    func spaces(_ selection: [String], first count: Int) -> [Space] {
        guard !selection.isEmpty else { return Array(spaces.prefix(count)) }
        return selection.unique.prefix(count).compactMap { id in spaces.first { $0.id == id } }
    }

    /// Was das Widget „Spieltisch“ zeigt.
    enum TableSelection {
        case none
        /// Die gewählte Runde gibt es nicht mehr.
        case gone
        case one(Table)
        /// Mehrere, neueste zuerst.
        case all([Table])

        /// Wo nur eine Runde hineinpasst.
        var newest: Table? {
            switch self {
            case .none, .gone: nil
            case .one(let table): table
            case .all(let tables): tables.first
            }
        }
    }

    /// Eine verschwundene Runde wird nicht ersetzt. Ohne Auswahl alle, außer es
    /// läuft gerade ein Spielabend. Der bleibt auch stehen, wenn inzwischen
    /// jemand in einer anderen Runde schreibt.
    func tables(_ selection: String?, now: Date) -> TableSelection {
        if let selection, selection != Table.allId {
            return tables.first { $0.id == selection }.map { .one($0) } ?? .gone
        }
        guard let newest = tables.first else { return .none }
        if tables.count == 1 { return .one(newest) }
        return tables.first { $0.isPlaying(now) }.map { .one($0) } ?? .all(tables)
    }

    /// Wann der laufende Spielabend ohne neue Nachricht vorbei ist.
    func eveningEnds(after now: Date) -> Date? {
        tables.compactMap(\.playsUntil).filter { $0 >= now }.max()
    }

    /// Der ungelesene Chat, wenn es genau einer ist.
    var onlyUnreadChat: Row? {
        guard unread.chats == 1 else { return nil }
        let rows = chats.filter { $0.unread > 0 }
        if rows.count == 1 { return rows[0] }
        let counting = rows.filter(\.countsAsUnread)
        return counting.count == 1 ? counting[0] : nil
    }

    /// Die obersten ungelesenen Chats, stumme nur, wenn es keine anderen gibt.
    func topUnread(_ count: Int) -> [Row] {
        let rows = chats.filter { $0.unread > 0 }
        let counting = rows.filter(\.countsAsUnread)
        return Array((counting.isEmpty ? rows : counting).prefix(count))
    }
}

extension [String] {
    /// Die Einstellung lässt dieselbe Person zweimal zu, `ForEach` nicht.
    fileprivate var unique: [String] {
        var seen = Set<String>()
        return filter { seen.insert($0).inserted }
    }
}
