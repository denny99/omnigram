//
//  HomeWidgetPushWriter.swift
//  Notification Service Extension
//
//  Messenger: Trägt eine Nachricht aus einem Push für die Homescreen-Widgets
//  nach (docs/HOME_WIDGETS.md, „Nachträge“). Die App läuft dabei meist nicht
//  und kann ihren Snapshot nicht erneuern; das Widget führt beides zusammen
//  (HomeWidgetStore.swift).
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher nur
//  Foundation.
//

import Foundation

extension HomeWidgetStore {

    /// Eine Datei je Nachricht, damit sich App und Extension nie überschreiben.
    /// `false`, wenn die App noch keinen Snapshot geschrieben hat oder niemand
    /// angemeldet ist. Name und Text bleiben weg, wo der Snapshot sie verbietet.
    @discardableResult
    func add(_ push: HomeWidgetPush, eventId: String) throws -> Bool {
        let snapshot = try load()
        guard snapshot.state == .ready else { return false }
        let allowed = push.allowed(by: snapshot)
        let fields: [String: Any?] = [
            "version": 1, "client": allowed.client, "roomId": allowed.roomId,
            "eventId": eventId, "time": allowed.time, "title": allowed.title,
            "preview": allowed.preview, "text": allowed.isText, "offer": allowed.isOffer,
        ]
        let data = try JSONSerialization.data(withJSONObject: fields.compactMapValues { $0 })
        let folder = directory.appendingPathComponent("pushes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Derselbe Push kann zweimal kommen und darf nur einmal zählen: Der Name
        // hängt am Event.
        let name = Data(eventId.utf8).base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
        try data.write(to: folder.appendingPathComponent("\(name).json"), options: .atomic)
        return true
    }
}

extension HomeWidgetPush {

    /// `nil` für Bearbeitungen (keine neue Nachricht) und ohne Zeit. `preview`
    /// entfällt bei „Nach dem Lesen löschen“ (lib/person_chat/delete_on_read.dart).
    init?(
        client: String, roomId: String, event: [String: Any], content: [String: Any],
        title: String, preview: String?
    ) {
        let relation = content["m.relates_to"] as? [String: Any]
        guard let time = event["origin_server_ts"] as? Int,
            relation?["rel_type"] as? String != "m.replace"
        else { return nil }
        let isDeletedOnRead = content["com.deltastone.delete_on_read"] as? Bool == true
        let line = preview?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.init(
            client: client, roomId: roomId, time: time, title: title,
            preview: isDeletedOnRead ? nil : line.map { String($0.prefix(160)) },
            isText: ["m.text", "m.notice"].contains(content["msgtype"] as? String),
            // Vor dem Kürzen: Das Kennzeichen steht ganz am Ende.
            isOffer: (content["body"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .hasSuffix("(Zahl oder eigene Worte)") ?? false
        )
    }
}
