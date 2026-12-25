//
//  HomeWidgetRefresh.swift
//  Omnigram Widgets
//
//  Messenger: Holt vor dem Zeichnen frische Werte vom Homeserver, solange die
//  App nicht läuft (docs/HOME_WIDGETS.md, „Selbst nachladen“). Was nicht
//  rechtzeitig oder nicht vom richtigen Absender kommt, bleibt beim Stand aus
//  dem Snapshot.
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher ohne SwiftUI
//  und WidgetKit.
//

import Foundation
import Security

// MARK: - Zugang

/// Zugang eines Kontos, wie ihn das SDK im Schlüsselbund ablegt. Das Token geht
/// nur an den Homeserver, nie in Dateien oder Logs.
struct HomeWidgetAccount {
    let homeserver: URL
    let accessToken: String
    let userId: String
    /// `nil`: läuft nicht ab.
    let expiresAt: Date?

    init?(clientData: Data) {
        guard let client = try? JSONDecoder().decode([String: String].self, from: clientData),
            let accessToken = client["token"], let userId = client["user_id"],
            let homeserver = client["homeserver_url"].flatMap(URL.init(string:))
        else { return nil }
        self.homeserver = homeserver
        self.accessToken = accessToken
        self.userId = userId
        expiresAt = client["token_expires_at"].flatMap(Double.init)
            .map { Date(timeIntervalSince1970: $0 / 1000) }
    }

    /// Derselbe Eintrag wie in NotificationService.swift. Hier wird nur
    /// gelesen: Löst neben App und Mitteilungen noch jemand das Refresh-Token
    /// ein, ist das Konto abgemeldet.
    static func keychain(_ client: String) -> HomeWidgetAccount? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "flutter_secure_storage_service",
            kSecAttrAccount: "client_data_\(client)",
            kSecAttrAccessGroup: HomeWidgetStore.appGroup,
            kSecReturnData: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data
        else { return nil }
        return HomeWidgetAccount(clientData: data)
    }
}

// MARK: - Anfragen

/// Eine Anfrage an den Homeserver eines Kontos.
struct HomeWidgetRequest: Hashable {

    enum Target: Hashable {
        case state(room: String, type: String)
        /// Zustand einer Bridge über ihre Provisioning-API.
        case whoami(slug: String)
        /// Was ungelesen ist (HomeWidgetReads.swift).
        case notifications
    }

    let client: String
    let target: Target

    func url(for account: HomeWidgetAccount) -> URL? {
        guard var url = URLComponents(url: account.homeserver, resolvingAgainstBaseURL: false)
        else { return nil }
        let encode = HomeWidgetLink.encode
        var path = url.percentEncodedPath
        if path.hasSuffix("/") { path.removeLast() }
        switch target {
        case .state(let room, let type):
            path += "/_matrix/client/v3/rooms/\(encode(room))/state/\(encode(type))"
            // Der bloße Inhalt nennt den Absender nicht.
            url.percentEncodedQuery = "format=event"
        case .whoami(let slug):
            path += "/_matrix/provision/\(encode(slug))/v3/whoami"
            url.percentEncodedQuery = "user_id=\(encode(account.userId))"
        case .notifications:
            path += "/_matrix/client/v3/notifications"
            url.percentEncodedQuery = "limit=\(HomeWidgetNotifications.limit)"
        }
        url.percentEncodedPath = path
        return url.url
    }
}

enum HomeWidgetAnswer {
    case data(Data)
    /// Der Homeserver kennt den Zustand nicht: Er wurde nie gesetzt.
    case missing
}

/// Was fehlt, kam nicht oder nicht rechtzeitig.
typealias HomeWidgetAnswers = [HomeWidgetRequest: HomeWidgetAnswer]

// MARK: - Laden

struct HomeWidgetRefresh {

    /// Der Abschnitt des Snapshots, den ein Widget frisch braucht.
    enum Section {
        /// `table` samt dem, was in den Runden ungelesen ist.
        case gaming, networks, table, home, unread

        /// Wann das Widget wieder fragt. Das System erlaubt ihm nur einige
        /// Dutzend Mal am Tag.
        func reloadMinutes(_ snapshot: HomeWidgetSnapshot, now: Date) -> Double {
            switch self {
            case .gaming, .table: return 15
            case .networks, .home: return 30
            case .unread:
                // Was gerade kam, liest man oft bald auf einem anderen Gerät.
                let newest = snapshot.unread.known.values
                    .flatMap { [$0.latest].compactMap { $0 } + $0.pushes }.max() ?? 0
                return now.timeIntervalSince1970 - Double(newest) / 1000 < 60 * 60 ? 10 : 30
            }
        }
    }

    var account: (String) -> HomeWidgetAccount? = HomeWidgetAccount.keychain
    var configuration = URLSessionConfiguration.ephemeral
    var parallel = 6
    var requestTimeout: TimeInterval = 5
    var totalTimeout: TimeInterval = 12
    var now: () -> Date = { .now }

    func refresh(
        _ section: Section, of snapshot: HomeWidgetSnapshot
    ) async -> HomeWidgetSnapshot {
        let requests = snapshot.requests(for: section)
        guard !requests.isEmpty else { return snapshot }
        let answers = await load(requests)
        guard !answers.isEmpty else { return snapshot }
        return snapshot.applying(answers, to: section, now: Int(now().timeIntervalSince1970 * 1000))
    }

    private enum Step {
        case answer(HomeWidgetRequest, HomeWidgetAnswer?)
        case timeUp
    }

    private func load(_ requests: [HomeWidgetRequest]) async -> HomeWidgetAnswers {
        var waiting = authorized(requests)[...]
        guard !waiting.isEmpty else { return [:] }
        configuration.timeoutIntervalForRequest = requestTimeout
        // Der andere zählt nach jedem Häppchen von vorn.
        configuration.timeoutIntervalForResource = requestTimeout
        configuration.waitsForConnectivity = false
        let session = URLSession(
            configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil
        )
        defer { session.invalidateAndCancel() }

        return await withTaskGroup(of: Step.self) { [parallel, totalTimeout] group in
            group.addTask {
                try? await Task.sleep(for: .seconds(totalTimeout))
                return .timeUp
            }
            var answers = HomeWidgetAnswers()
            var running = 0
            while true {
                while running < parallel, let (request, urlRequest) = waiting.popFirst() {
                    running += 1
                    group.addTask {
                        .answer(request, await Self.answer(to: urlRequest, in: session))
                    }
                }
                // Ist die Zeit um, zählt, was schon da ist.
                guard running > 0, case .answer(let request, let answer) = await group.next()
                else { break }
                running -= 1
                answers[request] = answer
            }
            group.cancelAll()
            return answers
        }
    }

    /// Nur Anfragen von Konten, deren Token noch gilt.
    private func authorized(
        _ requests: [HomeWidgetRequest]
    ) -> [(HomeWidgetRequest, URLRequest)] {
        let soon = now().addingTimeInterval(30)
        var accounts: [String: HomeWidgetAccount] = [:]
        for client in Set(requests.map(\.client)) {
            guard let account = account(client), account.expiresAt.map({ $0 >= soon }) ?? true
            else { continue }
            accounts[client] = account
        }
        return requests.compactMap { request in
            guard let account = accounts[request.client], let url = request.url(for: account)
            else { return nil }
            var urlRequest = URLRequest(url: url)
            urlRequest.setValue(
                "Bearer \(account.accessToken)", forHTTPHeaderField: "Authorization"
            )
            return (request, urlRequest)
        }
    }

    private static func answer(
        to request: URLRequest, in session: URLSession
    ) async -> HomeWidgetAnswer? {
        guard let (data, response) = try? await session.data(for: request),
            let status = (response as? HTTPURLResponse)?.statusCode
        else { return nil }
        if (200..<300).contains(status) { return .data(data) }
        // Ein 404 ohne diesen Code kommt vom Proxy, etwa während eines
        // Neustarts.
        let error = try? JSONDecoder().decode(MatrixError.self, from: data)
        return status == 404 && error?.errcode == "M_NOT_FOUND" ? .missing : nil
    }

    private struct MatrixError: Decodable {
        let errcode: String
    }

    /// Eine Weiterleitung trüge das Token zu einem anderen Server.
    private final class RefuseRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

// MARK: - Einarbeiten

private enum StateType {
    static let topic = "m.room.topic"
    static let clients = "com.deltastone.teamspeak.clients"
    static let house = "com.deltastone.zuhause.status"
    static let marker = "com.deltastone.presentation"
    static let status = "com.deltastone.presentation.status"
    static let spotlight = "com.deltastone.presentation.spotlight"
    static let table = "com.deltastone.presentation.table"
}

extension HomeWidgetSnapshot {

    /// Wie viele Steam-Chats ein Widget höchstens abfragt.
    private static let maxFriends = 20
    /// Wie `_maxHeroes` in lib/home_widgets/home_widget_tables.dart.
    private static let maxHeroes = 8
    /// Vier Anfragen je Tisch.
    private static let maxTables = 3

    /// Was für `section` zu fragen ist. Bei `counts` zeigen die Widgets nur
    /// noch die Netze, für den Rest gäbe es auch nichts zu fragen.
    func requests(for section: HomeWidgetRefresh.Section) -> [HomeWidgetRequest] {
        guard state == .ready, privacy != .counts || section == .networks || section == .unread
        else { return [] }
        switch section {
        case .unread:
            return Set(unread.known.keys.compactMap { $0.split(separator: "|").first }).sorted()
                .map { HomeWidgetRequest(client: String($0), target: .notifications) }
        case .gaming:
            guard let gaming else { return [] }
            return gaming.voice.map(\.request)
                + gaming.friends.prefix(Self.maxFriends).map(\.request)
        case .networks:
            return networks.compactMap(\.request)
        case .table:
            // In fremden Gruppen gibt es keine Tisch-Daten.
            return tables.filter { $0.kind == .stage }.prefix(Self.maxTables).flatMap { table in
                [StateType.marker, StateType.status, StateType.spotlight, StateType.table]
                    .map(table.request)
            } + (tables.contains { $0.unread > 0 } ? requests(for: .unread) : [])
        case .home:
            return [home?.request].compactMap { $0 }
        }
    }

    func applying(
        _ answers: HomeWidgetAnswers, to section: HomeWidgetRefresh.Section, now: Int
    ) -> HomeWidgetSnapshot {
        var result = self
        switch section {
        case .unread: result = applyingReads(answers, now: now)
        case .gaming: result.gaming?.apply(answers, now: now)
        case .networks: result.networks = networks.compactMap { $0.applying(answers, now: now) }
        case .table:
            result = applyingReads(answers, now: now)
            result.table?.apply(answers, maxHeroes: Self.maxHeroes)
            for index in tables.indices {
                result.tables[index].apply(answers, maxHeroes: Self.maxHeroes)
            }
            result.tables = result.tables.newestFirst(by: \.updatedAt)
        case .home: result.home?.apply(answers, now: now)
        }
        return result
    }

    private func applyingReads(_ answers: HomeWidgetAnswers, now: Int) -> HomeWidgetSnapshot {
        applying(
            requests(for: .unread).reduce(into: [:]) { reads, request in
                guard let answer: HomeWidgetNotifications = answers.decode(request) else { return }
                reads.merge(self.reads(in: answer, client: request.client, now: now)) { $1 }
            }
        )
    }
}

/// Ein State-Event, wie es `?format=event` liefert.
private struct StateEvent<Content: Decodable>: Decodable {
    let sender: String
    let origin_server_ts: Int
    let content: Content
}

extension HomeWidgetAnswers {
    fileprivate func decode<T: Decodable>(_ request: HomeWidgetRequest) -> T? {
        guard case .data(let data) = self[request] else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    fileprivate func isMissing(_ request: HomeWidgetRequest) -> Bool {
        if case .missing = self[request] { true } else { false }
    }
}

extension HomeWidgetSnapshot.Gaming.Friend {
    fileprivate var request: HomeWidgetRequest {
        HomeWidgetRequest(client: client, target: .state(room: roomId, type: StateType.topic))
    }
}

extension HomeWidgetSnapshot.Gaming.Voice {
    fileprivate var request: HomeWidgetRequest {
        HomeWidgetRequest(client: client, target: .state(room: roomId, type: StateType.clients))
    }
}

extension HomeWidgetSnapshot.Gaming {

    private struct Topic: Decodable {
        let topic: String

        init(from decoder: Decoder) throws {
            topic = try HomeWidgetFields(decoder).value("topic") ?? ""
        }
    }

    private struct Clients: Decodable {
        let clients: [String]

        init(from decoder: Decoder) throws {
            clients = try HomeWidgetFields(decoder).names("clients")
        }
    }

    fileprivate mutating func apply(_ answers: HomeWidgetAnswers, now: Int) {
        for index in friends.indices {
            let request = friends[index].request
            if let event: StateEvent<Topic> = answers.decode(request) {
                // Die Bridge schreibt das laufende Spiel in das Thema.
                let game = event.content.topic.trimmingCharacters(in: .whitespacesAndNewlines)
                friends[index].game = game.isEmpty ? nil : game
            } else if answers.isMissing(request) {
                friends[index].game = nil
            } else {
                continue
            }
            updatedAt = now
        }
        for index in voice.indices {
            let request = voice[index].request
            if let event: StateEvent<Clients> = answers.decode(request),
                event.sender.hasPrefix("@teamspeakbot:")
            {
                voice[index].people = event.content.clients
            } else if answers.isMissing(request) {
                voice[index].people = []
            } else {
                continue
            }
            updatedAt = now
        }
    }
}

extension HomeWidgetSnapshot.Network {

    private struct Whoami: Decodable {
        let logins: [Login]
    }

    private struct Login: Decodable {
        /// `nil`: Der Zustand sagt nichts über die Verbindung.
        let isWorking: Bool?

        init(from decoder: Decoder) throws {
            let fields = try HomeWidgetFields(decoder)
            // Ältere Bridges nennen den Zustand nur oben.
            let nested: [String: String] = fields.dictionary("state")
            isWorking = switch nested["state_event"] ?? fields.value("state_event") {
            // Wie `bridgeStateHealth` in lib/networks/bridge_status.dart.
            case "CONNECTED", "RUNNING", "CONNECTING", "STARTING", "BACKFILLING": true
            case "TRANSIENT_DISCONNECT", "BAD_CREDENTIALS", "LOGGED_OUT", "UNKNOWN_ERROR",
                "BRIDGE_UNREACHABLE", "UNCONFIGURED":
                false
            default: nil
            }
        }
    }

    fileprivate var request: HomeWidgetRequest? {
        guard let slug, !slug.isEmpty else { return nil }
        return HomeWidgetRequest(client: client, target: .whoami(slug: slug))
    }

    /// `nil`, wenn dort niemand mehr angemeldet ist.
    fileprivate func applying(
        _ answers: HomeWidgetAnswers, now: Int
    ) -> HomeWidgetSnapshot.Network? {
        guard let whoami: Whoami = request.flatMap(answers.decode) else { return self }
        guard !whoami.logins.isEmpty else { return nil }
        var network = self
        network.checkedAt = now
        // Ein getrenntes Konto zählt, auch wenn ein anderes unklar ist.
        network.state = whoami.logins.contains { $0.isWorking == false }
            ? .disconnected
            : whoami.logins.contains { $0.isWorking == nil } ? .unknown : .connected
        return network
    }
}

extension HomeWidgetSnapshot.Table {

    private struct Status: Decodable {
        let entries: [String: Entry]

        init(from decoder: Decoder) throws {
            entries = try HomeWidgetFields(decoder).dictionary("entries")
        }
    }

    private struct Entry: Decodable {
        let values: [String: Scalar]
        let conditions: [String]
        let foe: Bool

        init(from decoder: Decoder) throws {
            let fields = try HomeWidgetFields(decoder)
            values = fields.dictionary("values")
            conditions = fields.list("conditions")
            foe = fields.value("foe") ?? false
        }
    }

    /// Text oder ganze Zahl.
    private struct Scalar: Decodable {
        let text: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            text = try (try? container.decode(String.self)) ?? "\(container.decode(Int.self))"
        }
    }

    private struct Turn: Decodable {
        let who: String
        let ask: String?

        init(from decoder: Decoder) throws {
            let fields = try HomeWidgetFields(decoder)
            who = fields.value("who") ?? ""
            ask = fields.value("ask")
        }
    }

    private struct Flags: Decodable {
        let paused: Bool
        let doing: String

        init(from decoder: Decoder) throws {
            let fields = try HomeWidgetFields(decoder)
            paused = fields.value("paused") ?? false
            doing = fields.value("doing") ?? ""
        }
    }

    /// Der Marker darf alles enthalten, hier zählt nur sein Absender.
    private struct Marker: Decodable {}

    fileprivate func request(_ type: String) -> HomeWidgetRequest {
        HomeWidgetRequest(client: client, target: .state(room: roomId, type: type))
    }

    fileprivate mutating func apply(_ answers: HomeWidgetAnswers, maxHeroes: Int) {
        guard let marker: StateEvent<Marker> = answers.decode(request(StateType.marker))
        else { return }

        /// `nil`: nichts Neues; `.some(nil)`: nie gesetzt.
        func content<T: Decodable>(_ type: String, _: T.Type) -> T?? {
            if answers.isMissing(request(type)) { return .some(nil) }
            guard let event: StateEvent<T> = answers.decode(request(type)),
                event.sender == marker.sender
            else { return nil }
            updatedAt = max(updatedAt, event.origin_server_ts)
            return event.content
        }

        if let status = content(StateType.status, Status.self) {
            heroes = Self.heroes(status?.entries ?? [:], max: maxHeroes)
        }
        if let turn = content(StateType.spotlight, Turn.self) {
            spotlight = turn.flatMap { $0.who.isEmpty ? nil : .init(who: $0.who, ask: $0.ask) }
        }
        if let flags = content(StateType.table, Flags.self) {
            paused = flags?.paused ?? false
            doing = flags?.doing
        }
    }

    /// Nach Namen sortiert: So schickt Synapse sie auch der App.
    private static func heroes(_ entries: [String: Entry], max: Int) -> [Hero] {
        let heroes = entries.sorted { $0.key < $1.key }.map { name, entry in
            Hero(
                name: name, foe: entry.foe,
                values: entry.values.sorted { $0.key < $1.key }.map { label, value in
                    Value(label: label, value: value.text, low: isLow(label, value.text))
                },
                conditions: entry.conditions
            )
        }
        return Array((heroes.filter { !$0.foe } + heroes.filter(\.foe)).prefix(max))
    }

    /// Ein Lebenswert bei höchstens 25 %, wie `StatusEntry` in
    /// lib/presentation/presentation_events.dart.
    static func isLow(_ label: String, _ value: String) -> Bool {
        let life = ["tp", "hp", "lp", "leben", "ausdauer", "health"]
        guard life.contains(label.trimmingCharacters(in: .whitespaces).lowercased()),
            let match = value.wholeMatch(
                of: #/\s*(-?\d+(?:[.,]\d+)?)\s*/\s*(\d+(?:[.,]\d+)?)\s*/#
            ),
            let now = Double(match.1.replacing(",", with: ".")),
            let max = Double(match.2.replacing(",", with: ".")), max > 0
        else { return false }
        return now / max <= 0.25
    }
}

extension HomeWidgetSnapshot.Home {

    private struct Values: Decodable {
        let updated: Int?
        let status: Status

        init(from decoder: Decoder) throws {
            let fields = try HomeWidgetFields(decoder)
            updated = fields.value("updated")
            status = Status(
                updatedAt: updated ?? 0,
                pvWatts: fields.number("pv_watts"),
                batteryPercent: fields.number("battery_percent"),
                lightsOn: fields.names("lights_on"),
                coversOpen: fields.names("covers_open"),
                climate: (fields.list("climate") as [Room]).map(\.climate),
                exposed: fields.names("exposed")
            )
        }
    }

    private struct Room: Decodable {
        let climate: Climate

        init(from decoder: Decoder) throws {
            let fields = try HomeWidgetFields(decoder)
            climate = Climate(
                name: try fields.require("name"), current: fields.number("current"),
                target: fields.number("target")
            )
        }
    }

    /// Den Raum nennt nur die Adresse zum Antippen.
    fileprivate var request: HomeWidgetRequest? {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let room = query.first(where: { $0.name == "id" })?.value,
            let client = query.first(where: { $0.name == "client" })?.value
        else { return nil }
        return HomeWidgetRequest(client: client, target: .state(room: room, type: StateType.house))
    }

    fileprivate mutating func apply(_ answers: HomeWidgetAnswers, now: Int) {
        guard let event: StateEvent<Values> = request.flatMap(answers.decode),
            event.sender.hasPrefix("@zuhausebot:")
        else { return }
        status = event.content.status
        checkedAt = now
    }
}

extension HomeWidgetFields {
    /// Matrix verbietet Kommazahlen in Events, Temperaturen kommen als Text.
    fileprivate func number(_ name: String) -> Double? {
        let number = value(name) ?? (value(name) as String?).flatMap(Double.init)
        return number.flatMap { $0.isFinite ? $0 : nil }
    }

    /// Namen ohne leere.
    fileprivate func names(_ name: String) -> [String] {
        list(name).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}
