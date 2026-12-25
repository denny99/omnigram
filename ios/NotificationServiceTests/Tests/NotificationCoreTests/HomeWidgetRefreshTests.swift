import XCTest

@testable import NotificationCore

/// Was die Widgets selbst vom Homeserver nachladen (docs/HOME_WIDGETS.md,
/// „Selbst nachladen“).
final class HomeWidgetRefreshTests: XCTestCase {

    private static let now = 1_766_700_000_000

    private var server: FakeServer!

    override func setUp() {
        server = FakeServer()
        FakeProtocol.server = server
    }

    override func tearDown() {
        FakeProtocol.server = nil
    }

    private func snapshot(
        _ change: (inout [String: Any]) -> Void = { _ in }
    ) throws -> HomeWidgetSnapshot {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // NotificationCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // NotificationServiceTests
            .deletingLastPathComponent()  // ios
            .deletingLastPathComponent()
            .appendingPathComponent("test/fixtures/home_widgets/snapshot_v1.json")
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any]
        )
        change(&json)
        return try JSONDecoder().decode(
            HomeWidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: json)
        )
    }

    private func account(expiresAt: Int? = nil) throws -> HomeWidgetAccount {
        var client = [
            "token": "geheim", "user_id": "@denny+1:example.org",
            "homeserver_url": "https://matrix.example.org/",
        ]
        client["token_expires_at"] = expiresAt.map(String.init)
        return try XCTUnwrap(HomeWidgetAccount(clientData: JSONEncoder().encode(client)))
    }

    private func refresh(_ account: HomeWidgetAccount?) -> HomeWidgetRefresh {
        var refresh = HomeWidgetRefresh()
        refresh.account = { $0 == "omnigram" ? account : nil }
        refresh.configuration.protocolClasses = [FakeProtocol.self]
        refresh.now = { Date(timeIntervalSince1970: Double(Self.now) / 1000) }
        return refresh
    }

    private func state(_ room: String, _ type: String) -> String {
        "/_matrix/client/v3/rooms/%21\(room)%3Aexample.org/state/\(type)?format=event"
    }

    private func whoami(_ slug: String) -> String {
        "/_matrix/provision/\(slug)/v3/whoami?user_id=%40denny%2B1%3Aexample.org"
    }

    private func event(
        _ content: [String: Any], from sender: String, at time: Int = 1_766_699_000_000
    ) -> FakeServer.Reply {
        .json(200, ["content": content, "sender": sender, "origin_server_ts": time])
    }

    // MARK: Gelesen

    func testAsksWhatIsStillUnread() async throws {
        let path = "/_matrix/client/v3/notifications?limit=200"
        server.replies[path] = .json(200, ["notifications": [], "next_token": "5"])
        for privacy in ["full", "counts"] {
            let stored = try snapshot { json in
                json["privacy"] = privacy
                if privacy == "counts" { for key in ["chats", "people", "spaces"] { json[key] = [] } }
            }
            let fresh = await refresh(try account()).refresh(.unread, of: stored)
            // Kim ist von Hand markiert.
            XCTAssertEqual(fresh.unread.chats, 1, privacy)
        }
        XCTAssertEqual(server.paths, [path, path])

        server.replies[path] = .json(200, ["notifications": [["room_id": "!a:x"]]])
        let broken = await refresh(try account()).refresh(.unread, of: try snapshot())
        XCTAssertEqual(broken.unread.chats, 5)

        // Nichts ungelesen, nichts zu fragen.
        let calm = try snapshot { $0["unread"] = ["chats": 0, "rooms": [], "times": [:]] }
        XCTAssertEqual(calm.requests(for: .unread), [])
    }

    func testAsksSoonerWhileSomethingIsNew() throws {
        let snapshot = try snapshot()
        func minutes(_ later: Double) -> Double {
            HomeWidgetRefresh.Section.unread.reloadMinutes(
                snapshot, now: Date(timeIntervalSince1970: 1_766_692_620 + later * 60)
            )
        }
        XCTAssertEqual([1, 59, 61].map(minutes), [10, 10, 30])
    }

    // MARK: Wer ist da

    private func gamingReplies() {
        server.replies[state("steam-robin", "m.room.topic")] =
            .json(404, ["errcode": "M_NOT_FOUND", "error": "Event not found."])
        server.replies[state("steam-sam", "m.room.topic")] =
            event(["topic": " Hades II "], from: "@steam_2:example.org")
        server.replies[state("ts-taverne", "com.deltastone.teamspeak.clients")] =
            event(["clients": ["Alex", " ", "Mia"]], from: "@teamspeakbot:example.org")
    }

    func testRefreshesGaming() async throws {
        gamingReplies()
        let gaming = try await refresh(account()).refresh(.gaming, of: snapshot()).gaming
        XCTAssertEqual(gaming?.friends.map(\.game), [nil, "Hades II"])
        XCTAssertEqual(gaming?.voice.map(\.people), [["Alex", "Mia"]])
        XCTAssertEqual(gaming?.updatedAt, Self.now)
        XCTAssertEqual(server.tokens, ["Bearer geheim"])
        XCTAssertEqual(server.paths.count, 3)
    }

    func testEmptyTopicMeansNotPlaying() async throws {
        server.replies[state("steam-robin", "m.room.topic")] =
            event(["topic": ""], from: "@steam_1:example.org")
        let gaming = try await refresh(account()).refresh(.gaming, of: snapshot()).gaming
        XCTAssertEqual(gaming?.friends.map(\.game), [nil, nil])
        XCTAssertEqual(gaming?.updatedAt, Self.now)
    }

    func testForeignSenderChangesNoVoiceChannel() async throws {
        server.replies[state("ts-taverne", "com.deltastone.teamspeak.clients")] =
            event(["clients": ["Mallory"]], from: "@mallory:example.org")
        let gaming = try await refresh(account()).refresh(.gaming, of: snapshot()).gaming
        XCTAssertEqual(gaming?.voice.map(\.people), [["Robin", "Alex"]])
        XCTAssertEqual(gaming?.updatedAt, 1_766_692_680_000)
    }

    func testAsksAtMostTwentyFriends() throws {
        let snapshot = try snapshot { json in
            var gaming = json["gaming"] as! [String: Any]
            let friend = (gaming["friends"] as! [[String: Any]])[0]
            gaming["friends"] = (0..<30).map { index in
                friend.merging(["roomId": "!\(index):example.org"]) { $1 }
            }
            json["gaming"] = gaming
        }
        XCTAssertEqual(snapshot.requests(for: .gaming).count, 21)
    }

    // MARK: Stand behalten

    func testUnauthorizedKeepsTheSnapshot() async throws {
        server.fallback = .json(401, ["errcode": "M_UNKNOWN_TOKEN"])
        let result = try await refresh(account()).refresh(.gaming, of: snapshot())
        try assertUnchanged(result)
        XCTAssertEqual(server.paths.count, 3)
    }

    /// So antwortet der Proxy, während der Homeserver neu startet.
    func testNotFoundWithoutMatrixErrorKeepsTheSnapshot() async throws {
        server.fallback = .text(404, "404 page not found")
        try await assertUnchanged(refresh(account()).refresh(.gaming, of: snapshot()))
    }

    func testRedirectKeepsTheTokenHome() async throws {
        server.fallback = .redirect("https://mallory.example.net/")
        try await assertUnchanged(refresh(account()).refresh(.gaming, of: snapshot()))
        XCTAssertEqual(server.hosts, ["matrix.example.org"])
    }

    func testExpiredTokenIsNeverSent() async throws {
        let snapshot = try snapshot()
        for seconds in [-60, 29] {
            let account = try account(expiresAt: Self.now + seconds * 1000)
            try await assertUnchanged(refresh(account).refresh(.gaming, of: snapshot))
        }
        XCTAssertEqual(server.paths, [])

        gamingReplies()
        let account = try account(expiresAt: Self.now + 31_000)
        let result = await refresh(account).refresh(.gaming, of: snapshot)
        XCTAssertEqual(result.gaming?.updatedAt, Self.now)
    }

    func testWithoutAccountNothingIsSent() async throws {
        try await assertUnchanged(refresh(nil).refresh(.gaming, of: snapshot()))
        XCTAssertEqual(server.paths, [])
    }

    func testSlowRequestKeepsOnlyItsOwnValue() async throws {
        gamingReplies()
        server.replies[state("steam-sam", "m.room.topic")] = .never
        var refresh = try refresh(account())
        refresh.requestTimeout = 0.3
        let gaming = try await refresh.refresh(.gaming, of: snapshot()).gaming
        XCTAssertEqual(gaming?.friends.map(\.game), [nil, nil])
        XCTAssertEqual(gaming?.voice.map(\.people), [["Alex", "Mia"]])
    }

    /// Nach der Gesamtzeit zählt, was bis dahin da war.
    func testTotalTimeoutKeepsWhatArrived() async throws {
        gamingReplies()
        server.replies[state("steam-robin", "m.room.topic")] = .never
        var refresh = try refresh(account())
        refresh.totalTimeout = 0.5
        let start = Date()
        let gaming = try await refresh.refresh(.gaming, of: snapshot()).gaming
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertEqual(gaming?.friends.map(\.game), ["Counter-Strike 2", "Hades II"])
        XCTAssertEqual(gaming?.updatedAt, Self.now)
    }

    func testNeverMoreThanSixAtOnce() async throws {
        server.fallback = .slow(0.05)
        let snapshot = try snapshot { json in
            var gaming = json["gaming"] as! [String: Any]
            let friend = (gaming["friends"] as! [[String: Any]])[0]
            gaming["friends"] = (0..<20).map { index in
                friend.merging(["roomId": "!\(index):example.org"]) { $1 }
            }
            json["gaming"] = gaming
        }
        _ = try await refresh(account()).refresh(.gaming, of: snapshot)
        XCTAssertEqual(server.paths.count, 21)
        XCTAssertEqual(server.mostAtOnce, 6)
    }

    func testHiddenNamesLoadOnlyNetworks() async throws {
        // Die App lässt diese Abschnitte bei `counts` weg, das Widget darf sich
        // nicht darauf verlassen.
        let snapshot = try snapshot { $0["privacy"] = "counts" }
        for section in [HomeWidgetRefresh.Section.gaming, .table, .home] {
            _ = try await refresh(account()).refresh(section, of: snapshot)
        }
        XCTAssertEqual(server.paths, [])
        _ = try await refresh(account()).refresh(.networks, of: snapshot)
        XCTAssertEqual(server.paths, [whoami("signal"), whoami("whatsapp")])
    }

    private func assertUnchanged(
        _ snapshot: HomeWidgetSnapshot, line: UInt = #line
    ) throws {
        let gaming = snapshot.gaming
        XCTAssertEqual(gaming?.friends.map(\.game), ["Counter-Strike 2", nil], line: line)
        XCTAssertEqual(gaming?.voice.map(\.people), [["Robin", "Alex"]], line: line)
        XCTAssertEqual(gaming?.updatedAt, 1_766_692_680_000, line: line)
    }

    // MARK: Netze

    private func logins(_ states: [String?]) -> FakeServer.Reply {
        .json(200, ["logins": states.map { ["id": "1", "state": ["state_event": $0]] }])
    }

    func testRefreshesNetworks() async throws {
        server.replies[whoami("signal")] = logins(["CONNECTED", "BACKFILLING"])
        server.replies[whoami("whatsapp")] = logins([])
        let networks = try await refresh(account()).refresh(.networks, of: snapshot()).networks
        XCTAssertEqual(networks.map(\.id), ["signal", "discord", "googlechat"])
        XCTAssertEqual(networks.map(\.state), [.connected, .connected, .unknown])
        XCTAssertEqual(networks.map(\.checkedAt), [Self.now, 1_766_606_400_000, nil])
        // Discord und Google Chat haben keinen `slug`.
        XCTAssertEqual(server.paths, [whoami("signal"), whoami("whatsapp")])
    }

    func testNetworkStates() async throws {
        let cases: [([String?], HomeWidgetSnapshot.Network.State)] = [
            (["CONNECTED", "BAD_CREDENTIALS"], .disconnected),
            (["TRANSIENT_DISCONNECT"], .disconnected),
            (["SOMETHING_NEW", "LOGGED_OUT"], .disconnected),
            (["CONNECTED", "SOMETHING_NEW"], .unknown),
            (["CONNECTED", nil], .unknown),
            (["RUNNING", "STARTING"], .connected),
        ]
        for (states, expected) in cases {
            server.replies[whoami("whatsapp")] = logins(states)
            let result = try await refresh(account()).refresh(.networks, of: snapshot())
            XCTAssertEqual(result.networks.first?.state, expected, "\(states)")
        }

        // Ältere Bridges nennen den Zustand nur oben.
        server.replies[whoami("whatsapp")] =
            .json(200, ["logins": [["state_event": "UNKNOWN_ERROR"]]])
        let result = try await refresh(account()).refresh(.networks, of: snapshot())
        XCTAssertEqual(result.networks.first?.state, .disconnected)
    }

    func testBrokenBridgeKeepsTheNetwork() async throws {
        let replies: [FakeServer.Reply] = [
            .json(200, [:]), .text(200, "<html>"), .json(404, ["errcode": "M_NOT_FOUND"]),
            .json(500, [:]), .text(502, ""),
        ]
        for reply in replies {
            server.replies[whoami("whatsapp")] = reply
            let result = try await refresh(account()).refresh(.networks, of: snapshot())
            XCTAssertEqual(result.networks.count, 4)
            XCTAssertEqual(result.networks[0].state, .connected)
            XCTAssertEqual(result.networks[0].checkedAt, 1_766_692_500_000)
        }
    }

    // MARK: Spieltisch

    private let studio = "@dndstudiobot:example.org"

    private func presentation(_ type: String) -> String {
        state("tisch", "com.deltastone.presentation\(type)")
    }

    func testRefreshesTable() async throws {
        server.replies[presentation("")] = event(["presenters": [studio]], from: studio)
        server.replies[presentation(".status")] = event(
            [
                "entries": [
                    "Wolf": ["values": ["TP": 12], "conditions": [], "foe": true],
                    "Lia": ["values": ["HP": "4/19", "AC": "15"], "conditions": ["vergiftet"]],
                    "Brór": ["values": ["HP": "18/22", "Rage": true], "foe": false],
                ]
            ], from: studio
        )
        server.replies[presentation(".spotlight")] = event(["who": ""], from: studio)
        server.replies[presentation(".table")] =
            event(["paused": true, "doing": "drawing"], from: studio, at: 1_766_699_500_000)

        let refreshed = try await refresh(account()).refresh(.table, of: snapshot())
        let table = try XCTUnwrap(refreshed.tables.first)
        XCTAssertEqual(table.heroes.map(\.name), ["Brór", "Lia", "Wolf"])
        XCTAssertEqual(table.heroes.map(\.foe), [false, false, true])
        XCTAssertEqual(
            table.heroes.map { $0.values.map { "\($0.label) \($0.value) \($0.low)" } },
            [["HP 18/22 false"], ["AC 15 false", "HP 4/19 true"], ["TP 12 false"]]
        )
        XCTAssertEqual(table.heroes[1].conditions, ["vergiftet"])
        XCTAssertNil(table.spotlight)
        XCTAssertTrue(table.paused)
        XCTAssertEqual(table.doing, "drawing")
        // Die letzte Änderung, nicht die Abfrage: Der Abend kann lange her sein.
        XCTAssertEqual(table.updatedAt, 1_766_699_500_000)
        // Die Live Activity liest nur `table`.
        XCTAssertEqual(refreshed.table?.doing, "drawing")
        XCTAssertEqual(refreshed.table?.updatedAt, 1_766_699_500_000)
        // Fremde Gruppen haben keine Tisch-Daten.
        XCTAssertEqual(server.paths.filter { $0.contains("/state/") }.count, 4)
        // Im „Coup“ ist etwas ungelesen.
        XCTAssertEqual(server.paths.count, 5)
    }

    func testAsksForTheThreeLatestStages() async throws {
        let snapshot = try snapshot { json in
            let tables = json["tables"] as! [[String: Any]]
            json["tables"] = Array(tables[1...]) + (0..<5).map { index in
                tables[0].merging([
                    "roomId": "!tisch\(index):example.org", "title": "Tisch \(index)",
                    "updatedAt": 1_766_600_000_000 - index,
                ]) { $1 }
            }
        }
        let rooms = Set(snapshot.requests(for: .table).compactMap { request -> String? in
            if case .state(let room, _) = request.target { room } else { nil }
        })
        XCTAssertEqual(
            rooms, ["!tisch0:example.org", "!tisch1:example.org", "!tisch2:example.org"]
        )

        // Wo gerade etwas passiert, das rückt nach oben.
        let marker = "com.deltastone.presentation"
        server.replies[state("tisch2", marker)] = event([:], from: studio)
        server.replies[state("tisch2", "\(marker).table")] = event(["doing": "speaking"], from: studio)
        let tables = try await refresh(account()).refresh(.table, of: snapshot).tables
        XCTAssertEqual(
            tables.map(\.title),
            ["Tisch 2", "Der Coup", "Roadtrip-Horror", "Tisch 0", "Tisch 1", "Tisch 3", "Tisch 4"]
        )
    }

    func testTableBelievesOnlyTheSenderOfTheMarker() async throws {
        server.replies[presentation("")] = event([:], from: studio)
        server.replies[presentation(".spotlight")] =
            event(["who": "Mallory"], from: "@mallory:example.org")
        server.replies[presentation(".table")] =
            event(["paused": true], from: "@mallory:example.org")
        server.replies[presentation(".status")] = .json(404, ["errcode": "M_NOT_FOUND"])
        var table = try await refresh(account()).refresh(.table, of: snapshot()).table
        XCTAssertEqual(table?.spotlight?.who, "Brór")
        XCTAssertEqual(table?.paused, false)
        XCTAssertEqual(table?.updatedAt, 1_766_692_740_000)
        XCTAssertEqual(table?.heroes.count, 0)

        // Ohne Marker zählt nichts.
        server.replies[presentation("")] = .json(404, ["errcode": "M_NOT_FOUND"])
        server.replies[presentation(".table")] = event(["paused": true], from: studio)
        table = try await refresh(account()).refresh(.table, of: snapshot()).table
        XCTAssertEqual(table?.paused, false)
        XCTAssertEqual(table?.heroes.count, 3)
    }

    func testLowLife() {
        typealias Table = HomeWidgetSnapshot.Table
        for value in ["5/20", " 1 / 22 ", "0/10", "-3/10", "2,5/10"] {
            XCTAssertTrue(Table.isLow("Leben", value), value)
        }
        for value in ["6/20", "5", "5/0", "voll", "5/20 TP"] {
            XCTAssertFalse(Table.isLow("HP", value), value)
        }
        XCTAssertFalse(Table.isLow("Mana", "1/20"))
    }

    // MARK: Zuhause

    func testRefreshesHome() async throws {
        server.replies[state("zuhause", "com.deltastone.zuhause.status")] = event(
            [
                "updated": 1_766_698_000_000, "pv_watts": 512, "battery_percent": 41,
                "lights_on": ["Bad"], "covers_open": [],
                "climate": [
                    ["name": "Büro", "current": "19.5", "target": "nan"], ["current": "20"],
                ],
                "exposed": ["Jellyfin", ""],
            ], from: "@zuhausebot:example.org"
        )
        let home = try await refresh(account()).refresh(.home, of: snapshot()).home
        let status = try XCTUnwrap(home?.status)
        XCTAssertEqual(status.updatedAt, 1_766_698_000_000)
        XCTAssertEqual(status.pvWatts, 512)
        XCTAssertEqual(status.batteryPercent, 41)
        XCTAssertEqual(status.lightsOn, ["Bad"])
        XCTAssertEqual(status.coversOpen, [])
        XCTAssertEqual(status.climate.map(\.name), ["Büro"])
        XCTAssertEqual(status.climate.first?.current, 19.5)
        XCTAssertNil(status.climate.first?.target)
        XCTAssertEqual(status.exposed, ["Jellyfin"])
        XCTAssertEqual(home?.checkedAt, Self.now)
        XCTAssertEqual(home?.notice?.text, "Backup: Restic fertig")
    }

    func testForeignSenderChangesNothingAtHome() async throws {
        server.replies[state("zuhause", "com.deltastone.zuhause.status")] =
            event(["pv_watts": 1], from: "@zuhausebot-x:example.org")
        let home = try await refresh(account()).refresh(.home, of: snapshot()).home
        XCTAssertEqual(home?.status?.pvWatts, 3240)
        XCTAssertNil(home?.checkedAt)
    }
}

// MARK: - Attrappe

/// Antwortet statt des Homeservers und merkt sich, was er gefragt wurde.
private final class FakeServer: @unchecked Sendable {

    enum Reply {
        case json(Int, [String: Any])
        case text(Int, String)
        case redirect(String)
        /// Antwortet nach so vielen Sekunden mit 500.
        case slow(TimeInterval)
        case never
    }

    /// Nach Pfad samt Abfrage.
    var replies: [String: Reply] = [:]
    var fallback = Reply.json(500, [:])

    private let lock = NSLock()
    private var requests: [URLRequest] = []
    private var open = 0
    private(set) var mostAtOnce = 0

    var paths: [String] { requests.compactMap { Self.path($0) }.sorted() }
    var hosts: Set<String> { Set(requests.compactMap { $0.url?.host }) }
    var tokens: Set<String> {
        Set(requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") })
    }

    func start(_ request: URLRequest) -> Reply {
        lock.withLock {
            requests.append(request)
            open += 1
            mostAtOnce = max(mostAtOnce, open)
            return replies[Self.path(request) ?? ""] ?? fallback
        }
    }

    func finish() {
        lock.withLock { open -= 1 }
    }

    private static func path(_ request: URLRequest) -> String? {
        request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
            .map { "\($0.percentEncodedPath)?\($0.percentEncodedQuery ?? "")" }
    }
}

private final class FakeProtocol: URLProtocol {

    nonisolated(unsafe) static var server: FakeServer?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let server = Self.server else { return }
        switch server.start(request) {
        case .json(let status, let json):
            respond(status, try! JSONSerialization.data(withJSONObject: json))
        case .text(let status, let text):
            respond(status, Data(text.utf8))
        case .redirect(let target):
            let response = response(302, ["Location": target])
            client?.urlProtocol(
                self, wasRedirectedTo: URLRequest(url: URL(string: target)!),
                redirectResponse: response
            )
            respond(302, Data())
        case .slow(let seconds):
            // Alle Anfragen teilen sich diesen Thread, `sleep` hielte sie auf.
            Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { _ in
                self.respond(500, Data())
            }
        case .never:
            break
        }
    }

    private func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
        )!
    }

    private func respond(_ status: Int, _ data: Data) {
        Self.server?.finish()
        client?.urlProtocol(self, didReceive: response(status), cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
