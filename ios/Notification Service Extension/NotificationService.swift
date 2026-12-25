//
//  NotificationService.swift
//  Notification Extension
//
//  Created by Christian Pauly on 26.08.25.
//

import Foundation
import Intents
import UserNotifications
import WidgetKit
import os

class NotificationService: UNNotificationServiceExtension {

    // Messenger: die Mitteilung wird genau einmal ausgeliefert, entweder wenn
    // das Anreichern (Entschlüsseln, Namen vom Server) fertig ist oder kurz vor
    // Ablauf des Zeitbudgets mit dem bis dahin besten Stand.
    private let lock = NSLock()
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var bestAttemptContent: UNMutableNotificationContent?
    private var delivered = false
    private var enrichTask: Task<Void, Never>?
    /// Messenger (Upstream-PR #3160): Raum auf „nur Erwähnungen“ mit
    /// Weck-Regel. Solange keine Erwähnung feststeht, wird statt der Mitteilung
    /// ein leerer Inhalt ausgeliefert (auch bei Fehlern und Zeitablauf).
    private var suppressUnlessMentioned = false
    /// Messenger: Kommunikations-Mitteilung (Absenderbild, Fokus nach Person,
    /// Siri liest vor, auch in CarPlay). `replacesAttachment`: das Bild der
    /// Person bzw. Gruppe ersetzt das angehängte Bild. Gesetzt erst, wenn der
    /// Text feststeht und die Mitteilung nicht unterdrückt wird.
    private var communication: (intent: INSendMessageIntent, replacesAttachment: Bool)?
    /// Messenger: geladene Bilder je mxc-URL (Anhang und Intent laden sie nur einmal).
    private var avatarData: [String: Data] = [:]
    /// Messenger (Diagnose): Raum und letzter Grund ohne Text, für [PushDiagnostics].
    private var diagnosticRoomId: String?
    private var lastFailure: String?
    private var sawWakeupRule = false

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler:
            @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        bestAttemptContent =
            (request.content.mutableCopy() as? UNMutableNotificationContent)

        guard let bestAttemptContent = bestAttemptContent else {
            contentHandler(request.content)
            return
        }

        // Messenger: Inhalt der Push-Nachricht nie loggen (keine Inhalte, keine Schlüssel).
        os_log("[FluffyChatPushHelper] New message received")
        // Diagnose: Eintreffen extra, damit ein Absturz (Eintrag ohne
        // Ergebnis) von „nicht gestartet“ (gar kein Eintrag) zu trennen ist.
        PushDiagnostics.record(
            roomId: bestAttemptContent.userInfo["room_id"] as? String,
            outcome: "angekommen"
        )

        // Messenger: der eigene Sygnal schickt `unread_count` als Zahl und
        // `client_name` aus dem default_payload des Pushers; push.fluffychat.im
        // schickte `counts` und `devices` als JSON-Strings.
        var unread = bestAttemptContent.userInfo["unread_count"] as? Int
        if unread == nil, let countsJson = bestAttemptContent.userInfo["counts"] as? String,
            let counts = try? JSONDecoder().decode(
                NotificationCounts.self,
                from: countsJson.data(using: .utf8)!
            )
        {
            unread = counts.unread
        }

        if let unread = unread {
            bestAttemptContent.badge = NSNumber(integerLiteral: unread)
        }

        // Check if notification contains room ID and event ID:
        guard let roomId = bestAttemptContent.userInfo["room_id"] as? String,
            let eventId = bestAttemptContent.userInfo["event_id"] as? String
        else {
            os_log("[FluffyChatPushHelper] Room ID or Event ID is missing!")
            let emptyContent = UNMutableNotificationContent()
            emptyContent.badge = bestAttemptContent.badge
            contentHandler(emptyContent)
            return
        }

        diagnosticRoomId = roomId

        // Messenger: Antworten und „Als gelesen markieren“ in der Mitteilung
        // (Kategorie aus ios/Runner/AppDelegate.swift, NotificationReply).
        bestAttemptContent.categoryIdentifier = "message"

        // Set thread identifier and fallback body:
        bestAttemptContent.body = String(
            localized: "New message - open app to read",
            comment: "Default notification body"
        )

        // Set badge and fallback title:
        bestAttemptContent.title = String(
            localized: "\(unread ?? 1) unread messages",
            comment: "Default notification title"
        )

        // Fetch the client_name:
        var clientName = bestAttemptContent.userInfo["client_name"] as? String
        if clientName == nil,
            let devicesJson = bestAttemptContent.userInfo["devices"] as? String,
            let devices = try? JSONDecoder().decode(
                [NotificationDevice].self,
                from: devicesJson.data(using: .utf8)!
            )
        {
            clientName = devices.first?.data.client_name
        }
        guard let clientName = clientName else {
            bestAttemptContent.userInfo["error"] = "No client_name found in Push Notification!"
            logFailure("kein client_name")
            deliver()
            return
        }

        bestAttemptContent.threadIdentifier = "\(clientName)_\(roomId)"

        // Same keys flutter_local_notifications sets, so Dart can find and cancel this notification.
        // The identifier is the apns-collapse-id FluffyGate sets to the Dart notification id.
        // Messenger: der eigene Sygnal setzt keine collapse-id, dann eine
        // stabile Zahl aus Raum und Event; das Plugin braucht irgendeine.
        bestAttemptContent.userInfo["NotificationId"] =
            Int(request.identifier) ?? Self.stableId("\(clientName)_\(roomId)_\(eventId)")
        bestAttemptContent.userInfo["payload"] = "\(clientName)|\(roomId)|\(eventId)"
        // flutter_local_notifications forwards taps and actions only with these keys. All false
        // because in foreground the Dart push helper shows the notification itself.
        // Messenger: „Antworten“ und „Als gelesen markieren“ übernimmt trotzdem
        // NotificationReply in ios/Runner/AppDelegate.swift (ohne die App zu öffnen).
        // Ohne Firebase zeigt die App im Vordergrund nichts selbst; ob die
        // Mitteilung dann erscheint, entscheidet NotificationCenterDelegate
        // (AppDelegate.swift) mit der App, nicht diese Schalter.
        for key in ["presentAlert", "presentSound", "presentBadge"] {
            bestAttemptContent.userInfo[key] = false
        }

        // Create database path:
        guard let containerPath = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: "group.com.deltastone.chat-dev"
            ) else {
                os_log("[FluffyChatPushHelper] Unable to get container path!")
                logFailure("App Group")
                deliver()
                return
        }
        let databasePath = containerPath.appendingPathComponent("\(clientName).sqlite").path

        // Open database:
        let database: SqlCipherDatabase
        do {
            database = try getDatabase(path: databasePath)
        } catch {
            os_log("[FluffyChatPushHelper] Unable to open database: %{public}@", type: .error, String(describing: error))
            logFailure("Datenbank \(type(of: error))")
            bestAttemptContent.userInfo["error"] = String(describing: error)
            deliver()
            return
        }

        // Messenger (Upstream-PR #3160): verschlüsselter Raum auf „nur
        // Erwähnungen“? Dann hat die Weck-Regel den Push ausgelöst, und erst
        // das entschlüsselte Event entscheidet (enrich, MentionCheck).
        let pushRules = getPushRulesFromDatabase(database: database)
        if MentionCheck.hasWakeupRule(pushRules: pushRules, roomId: roomId) {
            suppressUnlessMentioned = true
            sawWakeupRule = true
            os_log("[FluffyChatPushHelper] Mentions-only room, waiting for decryption")
        }

        // Get room name:
        var roomName = getRoomNameFromDatabase(
            database: database,
            roomId: roomId
        )
        var roomAvatarUrl = getRoomAvatarFromDatabase(database: database, roomId: roomId)
        // Messenger: Raum noch nicht in der Datenbank (z. B. neue Mail von
        // jemand Neuem): Name und Bild holt enrich() vom Server.
        var roomKnown = true

        // Fall back to room heroes if no explicit room name
        if roomName == nil || roomAvatarUrl == nil {
            if let heroes = getRoomheroesFromDatabase(
                database: database,
                roomId: roomId
            ) {
                if !heroes.isEmpty {
                    roomName =
                        roomName
                        ?? heroes.map { hero in
                            hero.content.displayname
                                ?? String(localized: "Unknown user", comment: "Notification: member without a name")
                        }.joined(separator: ", ")
                    roomAvatarUrl = roomAvatarUrl ?? heroes.first?.content.avatar_url
                } else {
                    roomName = roomName ?? String(localized: "emptyChat", defaultValue: "Empty chat")
                }
            } else {
                roomKnown = roomName != nil
                roomName = roomName ?? String(localized: "newChat", defaultValue: "New chat")
            }
        }

        // Messenger (Umbenennen): selbst vergebener Name der Gruppe oder des
        // Gegenübers.
        let customNames = getCustomNamesFromDatabase(database: database)
        let partner = customNames.isEmpty
            ? nil : directPartner(database: database, roomId: roomId)
        if let customName = customNames[roomId] ?? partner.flatMap({ customNames[$0] }) {
            roomName = customName
            roomKnown = true
        }

        if let roomName = roomName {
            bestAttemptContent.title = roomName
            bestAttemptContent.userInfo["room_name"] = roomName
        }

        var hasAvatar = false
        if let roomAvatarUrl = roomAvatarUrl {
            bestAttemptContent.userInfo["room_avatar"] = roomAvatarUrl
            do {
                let attachment = try downloadAttachment(url: roomAvatarUrl, containerPath: containerPath)
                bestAttemptContent.attachments = [attachment]
                hasAvatar = true
            } catch {
                os_log("[FluffyChatPushHelper] Avatar not in cache")
            }
        }

        // Messenger: Absender und Text entschlüsseln, fehlende Namen vom Server.
        let context = PushContext(
            clientName: clientName,
            roomId: roomId,
            eventId: eventId,
            roomName: roomKnown ? roomName : nil,
            roomAvatarUrl: roomAvatarUrl,
            hasAvatar: hasAvatar,
            pushRules: pushRules,
            customNames: customNames,
            containerPath: containerPath
        )
        enrichTask = Task { [weak self] in
            await self?.enrich(context: context, database: database)
            self?.deliver()
        }
    }

    override func serviceExtensionTimeWillExpire() {
        // Called just before the extension will be terminated by the system.
        // Use this as an opportunity to deliver your "best attempt" at modified content, otherwise the original push payload will be used.
        os_log("[FluffyChatPushHelper] Time will expire, delivering best attempt")
        logFailure("Zeit abgelaufen")
        enrichTask?.cancel()
        deliver()
    }

    // MARK: - Messenger: Ausliefern

    private func deliver() {
        lock.lock()
        defer { lock.unlock() }
        guard !delivered, let contentHandler = contentHandler,
            let bestAttemptContent = bestAttemptContent
        else { return }
        delivered = true
        PushDiagnostics.record(
            roomId: diagnosticRoomId,
            outcome: (suppressUnlessMentioned ? "unterdrückt" : "gezeigt")
                + (lastFailure.map { ", ohne Text: \($0)" } ?? ", mit Text"),
            wakeupRule: sawWakeupRule
        )
        if suppressUnlessMentioned {
            // Messenger: keine Erwähnung in einem Raum auf „nur Erwähnungen“.
            // Leerer Inhalt ohne Titel und Text zeigt iOS nicht an; das Badge
            // bleibt unverändert (der Server zählt hier jede Nachricht mit).
            os_log("[FluffyChatPushHelper] Suppressed: no mention in mentions-only room")
            contentHandler(UNMutableNotificationContent())
            return
        }
        contentHandler(communicationContent(bestAttemptContent))
    }

    /// Messenger: die Mitteilung als Kommunikations-Mitteilung; bei jedem
    /// Fehler der bisherige Inhalt.
    private func communicationContent(
        _ content: UNMutableNotificationContent
    ) -> UNNotificationContent {
        guard let communication = communication else { return content }
        do {
            guard let base = content.mutableCopy() as? UNMutableNotificationContent else {
                return content
            }
            if communication.replacesAttachment { base.attachments = [] }
            return try base.updating(from: communication.intent)
        } catch {
            os_log("[FluffyChatPushHelper] No communication notification: %{public}@", Self.describe(error))
            return content
        }
    }

    /// Messenger: Warum die Mitteilung ohne Text bleibt, nur ins Systemprotokoll
    /// (Konsole, Prozess „Notification Service Extension“), ohne Inhalte und
    /// Schlüssel; die Mitteilung zeigt dann „Neue Nachricht“.
    private func logFailure(_ reason: String) {
        os_log("[FluffyChatPushHelper] Kein Mitteilungstext: %{public}@", reason)
        lock.lock()
        if lastFailure == nil { lastFailure = reason }
        lock.unlock()
    }

    private func isSuppressingUnlessMentioned() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return suppressUnlessMentioned
    }

    /// Ändert die Mitteilung, solange sie noch nicht ausgeliefert ist.
    private func update(_ change: (UNMutableNotificationContent) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !delivered, let bestAttemptContent = bestAttemptContent else { return }
        change(bestAttemptContent)
    }

    // MARK: - Messenger: Anreichern

    struct PushContext {
        let clientName: String
        let roomId: String
        let eventId: String
        /// Name aus der Datenbank; nil, wenn der Raum dort fehlt.
        let roomName: String?
        let roomAvatarUrl: String?
        let hasAvatar: Bool
        /// Inhalt von `m.push_rules` aus der Datenbank (für MentionCheck).
        let pushRules: [String: Any]?
        let customNames: [String: String]
        /// Ordner der App Group (Bild-Cache der App).
        let containerPath: URL
    }

    /// Holt das Event, entschlüsselt es mit der gespeicherten Megolm-Sitzung und
    /// setzt Titel, Text und Bild. Jeder Fehler lässt den bisherigen Stand stehen.
    private func enrich(context: PushContext, database: SqlCipherDatabase) async {
        let started = Date()
        let hasTime = { Date().timeIntervalSince(started) < 15 }

        guard let credentials = await getMatrixClient(clientName: context.clientName, database: database) else {
            os_log("[FluffyChatPushHelper] No credentials in database")
            logFailure("keine Zugangsdaten")
            return
        }
        let client = MatrixPushClient(credentials: credentials)
        let roomId = context.roomId
        let roomKnown = context.roomName != nil

        // Event und, für unbekannte Räume, Name und eigene Mitgliedschaft parallel.
        async let eventRequest = client.event(roomId: roomId, eventId: context.eventId)
        async let serverRoomName = roomKnown
            ? nil : Self.optional { try await client.stateContent(roomId: roomId, type: "m.room.name")?["name"] as? String }
        async let ownMember = roomKnown
            ? nil : Self.optional { try await client.stateContent(roomId: roomId, type: "m.room.member", stateKey: credentials.userId) }
        async let serverRoomAvatar = roomKnown || context.roomAvatarUrl != nil
            ? nil : Self.optional { try await client.stateContent(roomId: roomId, type: "m.room.avatar")?["url"] as? String }

        let event: [String: Any]
        do {
            event = try await eventRequest
        } catch {
            os_log("[FluffyChatPushHelper] Unable to fetch event: %{public}@", type: .error, Self.describe(error))
            logFailure("Event: \(Self.describe(error))")
            return
        }
        guard let type = event["type"] as? String,
            let sender = event["sender"] as? String,
            let content = event["content"] as? [String: Any]
        else {
            os_log("[FluffyChatPushHelper] Event without type, sender or content")
            logFailure("Event leer")
            return
        }

        // Absender: Datenbank, sonst Mitglieds-Event vom Server, sonst Profil.
        let storedSender = getUserFromDatabase(database: database, userId: sender, roomId: roomId)
        var senderName = Self.nonEmpty(storedSender?.content.displayname)
        var senderAvatar = storedSender?.content.avatar_url
        if senderName == nil, hasTime() {
            let member = await Self.optional {
                try await client.stateContent(roomId: roomId, type: "m.room.member", stateKey: sender)
            } ?? nil
            senderName = Self.nonEmpty(member?["displayname"] as? String)
            senderAvatar = senderAvatar ?? (member?["avatar_url"] as? String)
            if senderName == nil, hasTime() {
                let profile = await Self.optional { try await client.profile(userId: sender) }
                senderName = Self.nonEmpty(profile?["displayname"] as? String)
                senderAvatar = senderAvatar ?? (profile?["avatar_url"] as? String)
            }
        }
        let senderDisplayName =
            context.customNames[sender] ?? senderName ?? Self.localpart(sender)

        // Messenger (Upstream-PR #3160): unverschlüsselte Events hat der
        // Server selbst nach den Regeln bewertet; die Weck-Regel passt nur auf
        // `m.room.encrypted`.
        if type != "m.room.encrypted" {
            update { _ in suppressUnlessMentioned = false }
        }

        // Einladung (unverschlüsselt): „<Name> möchte chatten“.
        if type == "m.room.member", content["membership"] as? String == "invite",
            event["state_key"] as? String == credentials.userId
        {
            update { notification in
                if !roomKnown { notification.title = senderDisplayName }
                notification.body = NotificationText.inviteBody(inviterName: senderDisplayName)
            }
            await attachAvatar(
                mxc: context.hasAvatar ? nil : (context.roomAvatarUrl ?? senderAvatar),
                client: client,
                hasTime: hasTime
            )
            return
        }

        // Titel für Räume, die die App noch nicht kennt.
        let title: String
        if let known = context.roomName {
            title = known
        } else {
            let fetchedName = await serverRoomName
            title = Self.nonEmpty(fetchedName) ?? senderDisplayName
            update { notification in
                notification.title = title
                notification.userInfo["room_name"] = title
            }
        }

        // Inhalt: entschlüsseln oder (unverschlüsselt) direkt nehmen.
        let payload: MatrixEventPayload
        if type == "m.room.encrypted" {
            do {
                payload = try await decryptWithPendingKeys(
                    content: content, roomId: roomId, database: database,
                    userId: credentials.userId, client: client
                )
            } catch {
                os_log("[FluffyChatPushHelper] Not decrypted: %{public}@", type: .info, Self.describe(error))
                logFailure("Entschlüsseln: \(Self.describe(error))")
                if !isSuppressingUnlessMentioned() {
                    updateWidgets(context: context, event: event, content: [:], title: title, preview: nil)
                }
                let fetchedAvatar = await serverRoomAvatar
                await attachAvatar(
                    mxc: context.hasAvatar ? nil : (context.roomAvatarUrl ?? fetchedAvatar),
                    client: client,
                    hasTime: hasTime
                )
                return
            }
        } else {
            payload = MatrixEventPayload(type: type, content: content)
        }

        // Messenger (Upstream-PR #3160): im Raum auf „nur Erwähnungen“ nur
        // weiter, wenn das entschlüsselte Event den Nutzer hervorhebt.
        if type == "m.room.encrypted", isSuppressingUnlessMentioned() {
            let ownName = Self.nonEmpty(
                getUserFromDatabase(database: database, userId: credentials.userId, roomId: roomId)?
                    .content.displayname
            )
            guard MentionCheck.isHighlight(
                event: payload,
                sender: sender,
                userId: credentials.userId,
                displayName: ownName,
                pushRules: context.pushRules
            ) else {
                os_log("[FluffyChatPushHelper] No mention in mentions-only room")
                return
            }
            update { _ in suppressUnlessMentioned = false }
            os_log("[FluffyChatPushHelper] Mention in mentions-only room")
        }

        // Pass the event to the Dart SDK so it does not download it again.
        if let contentData = try? JSONSerialization.data(withJSONObject: payload.content) {
            update { notification in
                notification.userInfo["content"] = String(decoding: contentData, as: UTF8.self)
                notification.userInfo["type"] = payload.type
                notification.userInfo["sender"] = sender
            }
        }

        let ownMemberContent = await ownMember
        let isDirect = isDirectChat(database: database, roomId: roomId)
            ?? (ownMemberContent?["is_direct"] as? Bool == true)
            || senderDisplayName == title

        let hasBody: Bool
        if let body = NotificationText.body(
            for: payload, senderName: senderDisplayName, isDirect: isDirect
        ) {
            update { $0.body = body }
            hasBody = true
            updateWidgets(
                context: context, event: event, content: payload.content, title: title, preview: body)
            os_log("[FluffyChatPushHelper] Notification text set")
        } else {
            hasBody = false
            os_log("[FluffyChatPushHelper] Event type without text: %{public}@", payload.type)
            logFailure("Typ \(payload.type)")
        }

        let fetchedAvatar = await serverRoomAvatar
        let roomAvatar = context.roomAvatarUrl ?? fetchedAvatar
        if !context.hasAvatar {
            await attachAvatar(
                mxc: roomAvatar ?? (isDirect ? senderAvatar : nil),
                client: client,
                hasTime: hasTime
            )
        }

        // Messenger: Kommunikations-Mitteilung für Siri, CarPlay und Fokus;
        // nur mit Text (sonst bleibt „Neue Nachricht“, das soll Siri nicht
        // vorlesen) und nie für unterdrückte Pushes (oben schon zurück).
        if hasBody,
            let text = NotificationText.body(for: payload, senderName: senderDisplayName, isDirect: true)
        {
            await prepareCommunication(
                context: context,
                sender: sender,
                senderName: senderDisplayName,
                senderAvatar: senderAvatar,
                ownUserId: credentials.userId,
                groupName: isDirect ? nil : title,
                roomAvatar: roomAvatar,
                text: text,
                client: client,
                hasTime: hasTime
            )
        }
    }

    /// Messenger: dieselbe Nachricht für die Homescreen-Widgets. Ein Fehler
    /// hier darf die Mitteilung nie aufhalten.
    private func updateWidgets(
        context: PushContext, event: [String: Any], content: [String: Any],
        title: String, preview: String?
    ) {
        guard let store = HomeWidgetStore(),
            let push = HomeWidgetPush(
                client: context.clientName, roomId: context.roomId, event: event,
                content: content, title: title, preview: preview)
        else { return }
        do {
            if try store.add(push, eventId: context.eventId) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch {
            os_log("[FluffyChatPushHelper] Widgets not updated: %{public}@", Self.describe(error))
        }
    }

    /// Messenger: baut den INSendMessageIntent der eingehenden Nachricht,
    /// spendet ihn als INInteraction (Siri lernt Person und Unterhaltung) und
    /// merkt sich den Raum für Antworten mit Siri (SiriConversations). Was
    /// fehlschlägt, lässt die bisherige Mitteilung stehen.
    private func prepareCommunication(
        context: PushContext,
        sender: String,
        senderName: String,
        senderAvatar: String?,
        ownUserId: String,
        groupName: String?,
        roomAvatar: String?,
        text: String,
        client: MatrixPushClient,
        hasTime: () -> Bool
    ) async {
        guard !Task.isCancelled else { return }
        let senderImage = await loadAvatar(
            mxc: senderAvatar, containerPath: context.containerPath, client: client, hasTime: hasTime
        ).map { INImage(imageData: $0) }
        // Messenger: ein Geist, den die App einer Person zuordnet, wird die
        // Person (Siri kennt sie dann einmal, nicht je Netz).
        let persons = SiriConversations.loadPersons()
        let person = SiriConversations.person(
            userId: sender, displayName: senderName, image: senderImage,
            persons: persons
        )
        // Messenger (Teilen): gleiche Kennung wie die Spenden der App beim
        // Senden, damit eingehende Nachrichten denselben Vorschlag stärken.
        let conversation = SiriConversations.conversationIdentifier(
            roomId: context.roomId, directUserId: groupName == nil ? sender : nil,
            persons: persons
        )
        let intent = SiriConversations.incomingMessage(
            sender: person, ownUserId: ownUserId, conversationIdentifier: conversation,
            groupName: groupName, text: text
        )
        var replacesAttachment = groupName == nil && senderImage != nil
        if groupName != nil,
            let groupImage = await loadAvatar(
                mxc: roomAvatar, containerPath: context.containerPath, client: client, hasTime: hasTime
            )
        {
            intent.setImage(INImage(imageData: groupImage), forParameterNamed: \.speakableGroupName)
            replacesAttachment = true
        }

        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        // Messenger (Teilen): verlässt man den Chat, löscht die App die
        // Spenden über diese Gruppe (lib/utils/share_suggestions.dart).
        interaction.groupIdentifier = conversation
        do {
            try await interaction.donate()
        } catch {
            // Ohne Spende zeigt iOS die Mitteilung trotzdem mit Absender.
            os_log("[FluffyChatPushHelper] Interaction not donated: %{public}@", Self.describe(error))
        }

        SiriConversations.record(
            SiriConversations.Entry(
                clientName: context.clientName,
                roomId: context.roomId,
                eventId: context.eventId,
                directUserId: groupName == nil ? sender : nil,
                time: Date().timeIntervalSince1970
            )
        )
        update { _ in communication = (intent, replacesAttachment) }
    }

    /// Bild zu einer mxc-URL: aus dem Cache der App, sonst vom Server (wenn
    /// noch Zeit ist); nil, wenn es keins gibt.
    private func loadAvatar(
        mxc: String?, containerPath: URL, client: MatrixPushClient, hasTime: () -> Bool
    ) async -> Data? {
        guard let mxc = mxc else { return nil }
        if let known = withLock({ avatarData[mxc] }) { return known }
        var data = cachedAvatarUrl(mxc: mxc, containerPath: containerPath)
            .flatMap { try? Data(contentsOf: $0) }
        if data == nil, hasTime(), !Task.isCancelled {
            data = try? await client.thumbnail(mxc: mxc)
        }
        if let data = data { withLock { avatarData[mxc] = data } }
        return data
    }

    private func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    /// Wie `decrypt`; fehlt der Schlüssel in der Datenbank, sucht
    /// `PendingRoomKeys` ihn unter den ausstehenden To-Device-Nachrichten.
    private func decryptWithPendingKeys(
        content: [String: Any],
        roomId: String,
        database: SqlCipherDatabase,
        userId: String,
        client: MatrixPushClient
    ) async throws -> MatrixEventPayload {
        do {
            return try decrypt(content: content, roomId: roomId, database: database, userId: userId)
        } catch DecryptError.unknownSession {
            guard let sessionId = content["session_id"] as? String,
                let ciphertext = content["ciphertext"] as? String
            else { throw DecryptError.unknownSession }
            let plaintext = try await PendingRoomKeys.decrypt(
                ciphertext: ciphertext, roomId: roomId, sessionId: sessionId,
                userId: userId, database: database, client: client
            )
            guard let json = try? JSONSerialization.jsonObject(with: Data(plaintext.utf8))
                    as? [String: Any],
                let type = json["type"] as? String,
                let decryptedContent = json["content"] as? [String: Any],
                json["room_id"] as? String ?? roomId == roomId
            else { throw MegolmDecryptor.Failure.invalidPlaintext }
            os_log("[FluffyChatPushHelper] Decrypted with a pending room key", type: .info)
            return MatrixEventPayload(type: type, content: decryptedContent)
        }
    }

    private func decrypt(
        content: [String: Any],
        roomId: String,
        database: SqlCipherDatabase,
        userId: String
    ) throws -> MatrixEventPayload {
        guard content["algorithm"] as? String == "m.megolm.v1.aes-sha2",
            let sessionId = content["session_id"] as? String
        else { throw DecryptError.unsupportedAlgorithm }
        guard let row = try database.scalar(
                query: "SELECT v FROM box_inbound_group_session WHERE k=?",
                args: [sessionId]
            ),
            let session = StoredMegolmSession(json: row)
        else { throw DecryptError.unknownSession }
        guard session.roomId == roomId else { throw DecryptError.wrongRoom }
        return try MegolmDecryptor.fromAppBundle().decryptEvent(
            content: content, roomId: roomId, session: session, userId: userId
        )
    }

    /// Lädt ein Vorschaubild vom Server und hängt es an die Mitteilung.
    private func attachAvatar(
        mxc: String?, client: MatrixPushClient, hasTime: () -> Bool
    ) async {
        guard let mxc = mxc, hasTime(), !Task.isCancelled else { return }
        do {
            let data: Data
            if let known = withLock({ avatarData[mxc] }) {
                data = known
            } else {
                data = try await client.thumbnail(mxc: mxc)
                withLock { avatarData[mxc] = data }
            }
            let fileUrl = FileManager.default.temporaryDirectory
                .appendingPathComponent("notification_avatar_\(UUID().uuidString).jpg")
            try data.write(to: fileUrl)
            let attachment = try UNNotificationAttachment(
                identifier: "image", url: fileUrl, options: nil
            )
            update { notification in
                notification.attachments = [attachment]
                notification.userInfo["room_avatar"] = mxc
            }
        } catch {
            os_log("[FluffyChatPushHelper] Unable to download avatar: %{public}@", Self.describe(error))
        }
    }

    enum DecryptError: Error { case unsupportedAlgorithm, unknownSession, wrongRoom }

    /// Fehlerart ohne Inhalte für das Log.
    private static func describe(_ error: Error) -> String {
        switch error {
        case let error as MatrixPushClient.Failure: return "http \(error)"
        case let error as DecryptError: return "\(error)"
        case let error as MegolmDecryptor.Failure: return "vodozemac \(error)"
        case let error as PendingRoomKeys.Failure: return "ausstehend \(error)"
        case let error as URLError: return "url \(error.code.rawValue)"
        case let error as DatabaseKeyError: return "keychain \(error)"
        case let error as HttpRequestError: return "\(error)"
        default: return String(describing: type(of: error))
        }
    }

    private static func optional<T>(_ body: () async throws -> T?) async -> T? {
        try? await body()
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        return text
    }

    /// „@marvin:example.org“ → „marvin“.
    private static func localpart(_ userId: String) -> String {
        let withoutSigil = userId.hasPrefix("@") ? String(userId.dropFirst()) : userId
        return withoutSigil.split(separator: ":").first.map(String.init) ?? userId
    }

    /// Zugangsdaten aus `box_client` (Strings werden dort roh gespeichert).
    /// Messenger: nur noch Ersatz, falls der Keychain-Eintrag fehlt.
    func getCredentialsFromDatabase(database: SqlCipherDatabase) -> MatrixCredentials? {
        guard let rows = try? database.execute(
                query: "SELECT k, v FROM box_client WHERE k IN ('homeserver_url', 'token', 'user_id')"
            )
        else { return nil }
        var values: [String: String] = [:]
        for row in rows where row.count == 2 {
            if let key = row[0], let value = row[1] { values[key] = value }
        }
        guard let homeserver = values["homeserver_url"].flatMap(URL.init(string:)),
            let token = values["token"], !token.isEmpty,
            let userId = values["user_id"]
        else { return nil }
        return MatrixCredentials(homeserver: homeserver, accessToken: token, userId: userId)
    }

    /// Messenger: Inhalt von `m.push_rules` aus `box_account_data`; nil, wenn
    /// er fehlt oder nicht lesbar ist.
    func getPushRulesFromDatabase(database: SqlCipherDatabase) -> [String: Any]? {
        guard let json = try? database.scalar(
                query: "SELECT v FROM box_account_data WHERE k=?", args: ["m.push_rules"]
            )
        else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
    }

    /// Messenger (Umbenennen): selbst vergebene Namen je Matrix-ID.
    func getCustomNamesFromDatabase(database: SqlCipherDatabase) -> [String: String] {
        guard let json = try? database.scalar(
            query: "SELECT v FROM box_account_data WHERE k=?",
            args: [NotificationText.customNamesType]
        ) else { return [:] }
        return NotificationText.customNames(json: json)
    }

    /// Das Gegenüber eines Einzelchats laut `m.direct`.
    func directPartner(database: SqlCipherDatabase, roomId: String) -> String? {
        guard let json = try? database.scalar(
                query: "SELECT v FROM box_account_data WHERE k=?", args: ["m.direct"]
            ),
            let direct = try? JSONSerialization.jsonObject(with: Data(json.utf8))
                as? [String: Any]
        else { return nil }
        return direct.first { ($0.value as? [String])?.contains(roomId) == true }?.key
    }

    /// true/false, wenn `m.direct` in der Datenbank steht; nil sonst.
    func isDirectChat(database: SqlCipherDatabase, roomId: String) -> Bool? {
        guard let json = try? database.scalar(
                query: "SELECT v FROM box_account_data WHERE k=?", args: ["m.direct"]
            ),
            let direct = try? JSONSerialization.jsonObject(with: Data(json.utf8))
                as? [String: Any]
        else { return nil }
        let isDirect = direct.values.contains { ($0 as? [String])?.contains(roomId) == true }
        return isDirect ? true : nil
    }

    func getDatabase(path: String) throws -> SqlCipherDatabase {
        return try SqlCipherDatabase.open(path: path, key: readSecureStorage(key: "database_password"))
    }

    /// Same keychain item flutter_secure_storage uses with `groupId: group.com.deltastone.chat-dev`.
    func secureStorageQuery(key: String) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "flutter_secure_storage_service",
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: "group.com.deltastone.chat-dev",
        ]
    }

    func readSecureStorage(key: String) throws -> String {
        var query = secureStorageQuery(key: key)
        query[kSecReturnData as String] = true

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        guard status == errSecSuccess,
            let data = item as? Data,
            let value = String(data: data, encoding: .utf8)
        else {
            throw DatabaseKeyError.keychain(status)
        }
        return value
    }

    /// HTTP request which throws on non-2xx responses and returns the body.
    func httpRequest(
        _ url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.allHTTPHeaderFields = headers
        request.timeoutInterval = 5
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(status) else {
            throw HttpRequestError.unexpectedStatus(status)
        }
        return data
    }

    /// Loads homeserver and access token which the Dart SDK stores in the secure
    /// storage (`client_data_<clientName>`). With Matrix native OIDC, the token
    /// gets refreshed if it expires in under 5s (the app itself refreshes 30s+
    /// before, so we do not race it) and written back for the app.
    /// Messenger: fehlt der Keychain-Eintrag (App noch nicht mit SDK 20
    /// gestartet), die Zugangsdaten aus `box_client`; nil, wenn beides fehlt.
    @MainActor func getMatrixClient(clientName: String, database: SqlCipherDatabase) async -> MatrixCredentials? {
        // Chain calls of parallel notifications, so they don't refresh with the same refresh token:
        let task = Task { [previous = Self.lastMatrixClientTask] in
            _ = try? await previous?.value
            return try await self.loadMatrixClient(clientName: clientName)
        }
        Self.lastMatrixClientTask = task
        do {
            return try await task.value
        } catch {
            os_log("[FluffyChatPushHelper] No credentials in keychain: %{public}@", Self.describe(error))
            return getCredentialsFromDatabase(database: database)
        }
    }

    @MainActor private static var lastMatrixClientTask: Task<MatrixCredentials, Error>?

    private func loadMatrixClient(clientName: String) async throws -> MatrixCredentials {
        let storageKey = "client_data_\(clientName)"
        var client = try JSONDecoder().decode(
            [String: String].self,
            from: Data(readSecureStorage(key: storageKey).utf8)
        )
        guard let accessToken = client["token"],
            let userId = client["user_id"],
            let homeserver = client["homeserver_url"].flatMap(URL.init(string:))
        else {
            throw DatabaseKeyError.invalidData
        }

        guard let oidcClientId = client["oidc_client_id"],
            let refreshToken = client["refresh_token"],
            let expiresAtMs = client["token_expires_at"].flatMap(Double.init),
            Date(timeIntervalSince1970: expiresAtMs / 1000).timeIntervalSinceNow <= 5
        else {
            return MatrixCredentials(homeserver: homeserver, accessToken: accessToken, userId: userId)
        }

        os_log("[FluffyChatPushHelper] Refreshing access token...")

        let authMetadata = try JSONDecoder().decode(
            AuthMetadataJson.self,
            from: await httpRequest(homeserver.appendingPathComponent("_matrix/client/v1/auth_metadata"))
        )
        // shortcut: URLComponents does not escape "+" (means space in forms), fine for MAS tokens; encode manually if a server issues tokens with "+".
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken),
            URLQueryItem(name: "client_id", value: oidcClientId),
        ]
        let tokenResponse = try JSONDecoder().decode(
            OidcTokenResponseJson.self,
            from: await httpRequest(
                authMetadata.token_endpoint,
                method: "POST",
                headers: ["Content-Type": "application/x-www-form-urlencoded"],
                body: Data((form.percentEncodedQuery ?? "").utf8)
            )
        )

        // Same fields as MatrixSdkDatabase.storeClient(); nil removes the key like the SDK does.
        client["token"] = tokenResponse.access_token
        client["refresh_token"] = tokenResponse.refresh_token
        client["token_expires_at"] = tokenResponse.expires_in.map {
            String(Int64((Date().timeIntervalSince1970 + $0) * 1000))
        }
        let status = SecItemUpdate(
            secureStorageQuery(key: storageKey) as CFDictionary,
            [kSecValueData as String: try JSONEncoder().encode(client)] as CFDictionary
        )
        guard status == errSecSuccess else { throw DatabaseKeyError.keychain(status) }
        return MatrixCredentials(homeserver: homeserver, accessToken: tokenResponse.access_token, userId: userId)
    }

    /// Messenger: stabile Zahl für die NotificationId (Swifts hashValue
    /// ändert sich je Prozess), FNV-1a auf 31 Bit.
    static func stableId(_ text: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in text.utf8 {
            hash = (hash ^ UInt32(byte)) &* 16_777_619
        }
        return Int(hash & 0x7fff_ffff)
    }

    func getUserFromDatabase(
        database: SqlCipherDatabase,
        userId: String,
        roomId: String
    ) -> UserEventJson? {
        let roomMemberDatabaseKey = [roomId, userId].joined(separator: "|")
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_room_members WHERE k=?",
            args: [roomMemberDatabaseKey]
        ) else {
            return nil
        }
        return try? JSONDecoder().decode(
            UserEventJson.self,
            from: Data(event.utf8),
        )
    }

    func getRoomAvatarFromDatabase(database: SqlCipherDatabase, roomId: String)
        -> String?
    {
        // Database key format: "roomId|eventType|stateKey"
        let roomAvatarDatabaseKey = [roomId, "m.room.avatar", ""].joined(
            separator: "|"
        )
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_preload_room_states WHERE k=?",
            args: [roomAvatarDatabaseKey]
        ) else {
            return nil
        }
        
        let roomAvatarEvent = try? JSONDecoder().decode(
            RoomAvatarEventJson.self,
            from: event.data(using: .utf8)!
        )
        if let avatarUrl = roomAvatarEvent?.content.url, !avatarUrl.isEmpty {
            return avatarUrl
        }
        return nil
    }
    
    func getRoomNameFromDatabase(database: SqlCipherDatabase, roomId: String)
        -> String?
    {
        // Database key format: "roomId|eventType|stateKey"
        let roomNameDatabaseKey = [roomId, "m.room.name", ""].joined(
            separator: "|"
        )
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_preload_room_states WHERE k=?",
            args: [roomNameDatabaseKey]
        ) else {
            return nil
        }
        
        let roomNameEvent = try? JSONDecoder().decode(
            RoomNameEventJson.self,
            from: event.data(using: .utf8)!
        )
        if let name = roomNameEvent?.content.name, !name.isEmpty {
            return name
        }
        return nil
    }

    func getRoomheroesFromDatabase(database: SqlCipherDatabase, roomId: String)
        -> [UserEventJson]?
    {
        guard let event = try? database.scalar(
            query: "SELECT v FROM box_rooms WHERE k=?",
            args: [roomId]
        ) else {
            return nil
        }
        
        let room = try? JSONDecoder().decode(
            RoomJson.self,
            from: event.data(using: .utf8)!
        )
        let heroes = room?.summary.heroes.map { hero in
            return getUserFromDatabase(
                database: database,
                userId: hero,
                roomId: roomId
            )
        }.compactMap { $0 }
        return heroes
    }
    
    /// Messenger: Datei des Bildes im Cache der App (gleicher Name wie bisher
    /// in downloadAttachment); nil bei einer ungültigen mxc-URL.
    func cachedAvatarUrl(mxc url: String, containerPath: URL) -> URL? {
        let downloadDirectory = containerPath.appendingPathComponent("fluffychat_download_cache")
        let mxcComponents = url.replacingOccurrences(of: "mxc://", with: "").split(separator: "/")
        guard mxcComponents.count == 2 else { return nil }
        let host = String(mxcComponents[0]).replacingOccurrences(of: ".", with: "_")
        let mediaId = String(mxcComponents[1])
        return downloadDirectory.appendingPathComponent("notification_\(host)_\(mediaId).png")
    }

    func downloadAttachment(url: String, containerPath: URL) throws -> UNNotificationAttachment {
        guard let fileUrl = cachedAvatarUrl(mxc: url, containerPath: containerPath) else {
            throw NSError(domain: "FamedlyPushHelper", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid MXC URL format"])
        }

        // UNNotificationAttachment moves the file, so attach a copy to keep the cache:
        let tmpUrl = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).png")
        try FileManager.default.copyItem(at: fileUrl, to: tmpUrl)

        return try UNNotificationAttachment(identifier: "image", url: tmpUrl, options: nil)
    }
}

struct UserEventJson: Decodable {
    struct UserEventContentJson: Decodable {
        let displayname: String?
        let avatar_url: String?
    }
    let content: UserEventContentJson
}

struct RoomNameEventJson: Decodable {
    struct RoomNameEventContentJson: Decodable {
        let name: String?
    }
    let content: RoomNameEventContentJson
}

struct RoomAvatarEventJson: Decodable {
    struct RoomAvatarEventContentJson: Decodable {
        let url: String?
    }
    let content: RoomAvatarEventContentJson
}

struct RoomJson: Decodable {
    struct RoomSummaryJson: Decodable {
        let heroes: [String]
        enum CodingKeys: String, CodingKey {
            case heroes = "m.heroes"
        }
    }
    let summary: RoomSummaryJson
}

struct NotificationDevice: Decodable {
    struct NotificationDeviceData: Decodable {
        let client_name: String?
    }
    let data: NotificationDeviceData
}
struct NotificationCounts: Decodable {
    let unread: Int?
}

struct AuthMetadataJson: Decodable {
    let token_endpoint: URL
}

struct OidcTokenResponseJson: Decodable {
    let access_token: String
    let refresh_token: String?
    let expires_in: Double?
}

enum DatabaseKeyError: Error { case keychain(OSStatus), invalidData }
enum HttpRequestError: Error { case unexpectedStatus(Int) }

/// Messenger (Diagnose): was mit den letzten 30 Pushes geschah (je Push ein
/// Eintrag beim Eintreffen und einer beim Ausliefern), ohne Inhalte
/// (Zeit, Raum, Ergebnis, ob die Weck-Regel für „nur Erwähnungen“ galt). Liegt
/// in der App Group unter `push_last`; auslesen mit `xcrun devicectl device
/// copy from … --domain-type appGroupDataContainer --domain-identifier
/// group.com.deltastone.chat-dev --source
/// Library/Preferences/group.com.deltastone.chat-dev.plist`.
enum PushDiagnostics {
    static func record(roomId: String?, outcome: String, wakeupRule: Bool? = nil) {
        guard let defaults = UserDefaults(suiteName: "group.com.deltastone.chat-dev") else { return }
        var list = defaults.array(forKey: "push_last") as? [[String: String]] ?? []
        list.append([
            "time": ISO8601DateFormatter().string(from: Date()),
            "room": roomId ?? "",
            "outcome": outcome,
            "wakeup_rule": wakeupRule.map { $0 ? "ja" : "nein" } ?? "",
        ])
        if list.count > 60 { list.removeFirst(list.count - 60) }
        defaults.set(list, forKey: "push_last")
    }
}
