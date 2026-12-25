//
//  HomeWidgetEntities.swift
//  Omnigram Widgets
//
//  Messenger: Was man in der Einstellung eines Widgets auswählen kann, gelesen
//  aus dem Snapshot.
//
//  `entities(for:)` liefert auch für fehlende IDs etwas. Ließe die Abfrage sie
//  weg, hielte das System die Auswahl für leer, und das Widget zeigte wieder
//  die ersten Personen: nach dem Abmelden, bei `counts` oder wenn jemand nicht
//  mehr da ist.
//

import AppIntents
import SwiftUI

/// Ein Filter der Chatliste.
struct ChatFilterEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Chats")
    static let defaultQuery = ChatFilterQuery()

    let id: String
    let title: String?

    var displayRepresentation: DisplayRepresentation {
        if let title { return DisplayRepresentation(title: "\(title)") }
        return id == HomeWidgetSnapshot.Filter.allId ? "All" : "No longer available"
    }
}

struct ChatFilterQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [ChatFilterEntity] {
        let known = known()
        return identifiers.map { id in
            known.first { $0.id == id } ?? ChatFilterEntity(id: id, title: nil)
        }
    }

    func suggestedEntities() async throws -> [ChatFilterEntity] {
        known()
    }

    func defaultResult() async -> ChatFilterEntity? {
        let all = HomeWidgetSnapshot.Filter.allId
        return known().first { $0.id == all } ?? ChatFilterEntity(id: all, title: nil)
    }

    private func known() -> [ChatFilterEntity] {
        HomeWidgetStore.current?.filters.map { ChatFilterEntity(id: $0.id, title: $0.title) } ?? []
    }
}

struct PersonEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Person")
    static let defaultQuery = PersonQuery()

    let id: String
    let title: String?
    var avatar: String?

    var displayRepresentation: DisplayRepresentation {
        let image = avatar.flatMap(HomeWidgetStore.pickerImage).map {
            DisplayRepresentation.Image(data: $0, isTemplate: false, displayStyle: .circular)
        } ?? DisplayRepresentation.Image(systemName: "person.crop.circle")
        guard let title else {
            return DisplayRepresentation(title: "No longer available", image: image)
        }
        return DisplayRepresentation(title: "\(title)", image: image)
    }
}

struct PersonQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [PersonEntity] {
        let snapshot = HomeWidgetStore.current
        return identifiers.map { id in
            snapshot?.people([id], first: 1).first.map(PersonEntity.init)
                ?? PersonEntity(id: id, title: nil)
        }
    }

    func entities(matching string: String) async throws -> [PersonEntity] {
        try await suggestedEntities().filter {
            $0.title?.localizedStandardContains(string) ?? false
        }
    }

    func suggestedEntities() async throws -> [PersonEntity] {
        HomeWidgetStore.current?.people.map(PersonEntity.init) ?? []
    }
}

extension PersonEntity {
    fileprivate init(_ row: HomeWidgetSnapshot.Row) {
        self.init(id: row.id, title: row.title, avatar: row.avatar.file)
    }
}

struct SpaceEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Space")
    static let defaultQuery = SpaceQuery()

    let id: String
    let title: String?
    var avatar: String?

    var displayRepresentation: DisplayRepresentation {
        let image = avatar.flatMap(HomeWidgetStore.pickerImage).map {
            DisplayRepresentation.Image(data: $0)
        } ?? DisplayRepresentation.Image(systemName: "square.grid.2x2")
        guard let title else {
            return DisplayRepresentation(title: "No longer available", image: image)
        }
        return DisplayRepresentation(title: "\(title)", image: image)
    }
}

struct SpaceQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SpaceEntity] {
        let known = known()
        return identifiers.map { id in
            known.first { $0.id == id } ?? SpaceEntity(id: id, title: nil)
        }
    }

    func entities(matching string: String) async throws -> [SpaceEntity] {
        known().filter { $0.title?.localizedStandardContains(string) ?? false }
    }

    func suggestedEntities() async throws -> [SpaceEntity] {
        known()
    }

    private func known() -> [SpaceEntity] {
        HomeWidgetStore.current?.spaces.map {
            SpaceEntity(id: $0.id, title: $0.title, avatar: $0.avatar.file)
        } ?? []
    }
}

/// Eine Spielrunde.
struct TableEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Game")
    static let defaultQuery = TableQuery()

    let id: String
    let title: String?

    /// Als eigener Eintrag, sonst käme man von einer Runde nicht zurück.
    fileprivate static let all = TableEntity(id: HomeWidgetSnapshot.Table.allId, title: nil)

    var displayRepresentation: DisplayRepresentation {
        if let title { return DisplayRepresentation(title: "\(title)") }
        return id == Self.all.id ? "All Games" : "No longer available"
    }
}

struct TableQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TableEntity] {
        let known = known()
        return identifiers.map { id in
            known.first { $0.id == id } ?? TableEntity(id: id, title: nil)
        }
    }

    func entities(matching string: String) async throws -> [TableEntity] {
        known().filter { $0.title?.localizedStandardContains(string) ?? false }
    }

    func suggestedEntities() async throws -> [TableEntity] {
        [.all] + known()
    }

    func defaultResult() async -> TableEntity? { .all }

    private func known() -> [TableEntity] {
        HomeWidgetStore.current?.tables.map { TableEntity(id: $0.id, title: $0.title) } ?? []
    }
}

extension HomeWidgetStore {
    fileprivate static var current: HomeWidgetSnapshot? {
        guard let store = HomeWidgetStore() else { return nil }
        return try? store.load()
    }

    /// Als Daten, denn die Einstellung läuft in einem Prozess, der die App Group
    /// nicht lesen darf.
    fileprivate static func pickerImage(_ avatar: String) -> Data? {
        HomeWidgetStore()
            .flatMap { HomeWidgetImages.load($0.avatar(avatar), pixels: 120) }
            .flatMap { UIImage(cgImage: $0).pngData() }
    }
}
