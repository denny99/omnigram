import XCTest

@testable import NotificationCore

/// Was auf einem anderen Gerät gelesen wurde (docs/HOME_WIDGETS.md, „Gelesen“).
final class HomeWidgetReadsTests: XCTestCase {

    /// Zeit des Snapshots; die Abfrage kommt zehn Minuten später.
    private static let written = 1_766_692_800_000
    private static let now = written + 10 * 60_000

    private func fixture() throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test/fixtures/home_widgets/snapshot_v1.json"))
    }

    private func snapshot() throws -> HomeWidgetSnapshot {
        try JSONDecoder().decode(HomeWidgetSnapshot.self, from: fixture())
    }

    private func push(_ room: String, minutes: Int) -> HomeWidgetPush {
        HomeWidgetPush(
            client: "omnigram", roomId: "!\(room):example.org",
            time: Self.written + minutes * 60_000, title: room
        )
    }

    /// Was der Server noch als ungelesen führt, Minuten ab dem Snapshot.
    private func answer(
        _ unread: [(String, Int)], read: [(String, Int)] = [], delay: Int = 0
    ) throws -> HomeWidgetNotifications {
        func entry(_ room: String, _ minutes: Int, _ read: Bool) -> [String: Any] {
            let time = Self.written + minutes * 60_000
            return [
                "room_id": "!\(room):example.org", "ts": time + delay, "read": read,
                "event": ["origin_server_ts": time],
            ]
        }
        let entries = unread.map { entry($0.0, $0.1, false) } + read.map { entry($0.0, $0.1, true) }
        return try JSONDecoder().decode(
            HomeWidgetNotifications.self,
            from: JSONSerialization.data(withJSONObject: ["notifications": entries])
        )
    }

    private func applying(
        _ answer: HomeWidgetNotifications, to snapshot: HomeWidgetSnapshot, now: Int = now
    ) -> HomeWidgetSnapshot {
        snapshot.applying(snapshot.reads(in: answer, client: "omnigram", now: now))
    }

    private func counts(_ snapshot: HomeWidgetSnapshot) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: snapshot.chats.map { ($0.title, $0.unread) })
            .filter { $0.value > 0 }
    }

    func testReadElsewhere() throws {
        let before = try snapshot()
        XCTAssertEqual(before.unread.chats, 5)
        // Nur die Gruppe ist noch ungelesen. Kim ist von Hand markiert, davon
        // weiß der Server hier nichts.
        let after = applying(try answer([("gruppe", -12)], read: [("claude1", -8)]), to: before)
        XCTAssertEqual(counts(after), ["Familie Beispiel": 5, "Kim": 1])
        XCTAssertEqual(after.unread.chats, 2)
        XCTAssertEqual(after.unread.mentions, 1)
        XCTAssertEqual(
            Set(after.unread.known.keys),
            ["omnigram|!gruppe:example.org", "omnigram|!signal-kim:example.org"]
        )
        XCTAssertEqual(after.people.filter { $0.unread > 0 }.map(\.title), ["Kim"])
        // Mara gelesen, die Gruppe nicht.
        XCTAssertEqual(after.spaces.map(\.unread), [1, 0])

        let mention = applying(try answer([]), to: before)
        XCTAssertEqual(mention.unread.mentions, 0)
        XCTAssertFalse(mention.chats.contains(where: \.mention))
        XCTAssertEqual(mention.unread.chats, 1)
    }

    /// Sieben Nachrichten anderswo gelesen, danach kam eine neue.
    func testNewMessageAfterReadingElsewhere() throws {
        let pushes = (1...8).map { push("coup", minutes: $0) } + [push("wa-mara", minutes: 3)]
        let before = try snapshot().merging(pushes)
        XCTAssertEqual(counts(before)["coup"], 8)
        XCTAssertEqual(counts(before)["Mara Beispiel"], 3)
        XCTAssertEqual(before.unread.chats, 6)

        let after = applying(try answer([("coup", 8), ("wa-mara", 3)]), to: before)
        XCTAssertEqual(counts(after)["coup"], 1)
        XCTAssertEqual(counts(after)["Mara Beispiel"], 1)
        XCTAssertEqual(after.tables.first { $0.title == "Der Coup" }?.unread, 1)
        // Claude, Mail und die Gruppe sind gelesen.
        XCTAssertEqual(after.unread.chats, 3)

        // Alles ungelesen: nichts ändert sich.
        let all = (1...8).map { ("coup", $0) } + [("wa-mara", -3), ("wa-mara", 3)]
        XCTAssertEqual(counts(applying(try answer(all), to: before))["coup"], 8)
        XCTAssertEqual(counts(applying(try answer(all), to: before))["Mara Beispiel"], 3)
    }

    /// Synapse vergisst auch Ungelesenes nach einem Tag.
    func testOldMessagesProveNothing() throws {
        let before = try snapshot()
        let day = Self.written + 23 * 60 * 60_000
        XCTAssertEqual(counts(applying(try answer([]), to: before, now: day)), counts(before))
        XCTAssertNotEqual(
            counts(applying(try answer([]), to: before, now: day - 60 * 60_000)), counts(before)
        )
    }

    /// Eine volle Antwort sagt nichts über das, was älter ist als ihr Ende.
    func testFullAnswerProvesNothingBeyondItsEnd() throws {
        let before = try snapshot()
        let full = (0..<HomeWidgetNotifications.limit).map { ("laut", 9 - $0 / 40) }
        let after = applying(try answer(full), to: before)
        // Ihr Ende liegt nach dem Snapshot.
        XCTAssertEqual(counts(after), counts(before))
    }

    func testBrokenEntryIsNoAnswer() {
        for entry in [
            #"{"room_id":"!a:x","ts":1,"read":false}"#,
            #"{"room_id":"!a:x","ts":1,"event":{"origin_server_ts":1}}"#,
        ] {
            XCTAssertThrowsError(try JSONDecoder().decode(
                HomeWidgetNotifications.self, from: Data(#"{"notifications":[\#(entry)]}"#.utf8)
            ))
        }
    }

    /// Ohne `times` (App noch nicht aktualisiert) ist nur ein Nachtrag ein Beleg.
    func testOlderSnapshotStaysAsItIs() throws {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: fixture()) as? [String: Any]
        )
        var unread = try XCTUnwrap(json["unread"] as? [String: Any])
        unread["times"] = nil
        json["unread"] = unread
        let before = try JSONDecoder().decode(
            HomeWidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: json)
        )
        XCTAssertEqual(counts(applying(try answer([]), to: before)), counts(before))
    }

    /// Ohne Netz bleibt es gelesen, bis die App neu schreibt.
    func testReadsAreKept() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HomeWidgetStore(directory: directory)
        let file = directory.appendingPathComponent("snapshot.json")
        try fixture().write(to: file)

        let loaded = try store.load()
        XCTAssertEqual(loaded.reads, [:])
        let fresh = applying(try answer([("gruppe", -12)]), to: loaded)
        store.save(fresh.reads)
        XCTAssertEqual(counts(try store.load()), ["Familie Beispiel": 5, "Kim": 1])
        XCTAssertEqual(try store.load().unread.chats, 2)
        XCTAssertEqual(try store.load().reads, fresh.reads)

        // Eine neue Nachricht zählt wieder, und nur sie.
        let pushes = directory.appendingPathComponent("pushes")
        try FileManager.default.createDirectory(at: pushes, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: [
            "client": "omnigram", "roomId": "!wa-mara:example.org", "time": Self.now + 1,
        ]).write(to: pushes.appendingPathComponent("a.json"))
        XCTAssertEqual(counts(try store.load())["Mara Beispiel"], 1)

        let later = try String(decoding: fixture(), as: UTF8.self)
            .replacingOccurrences(of: "\"generatedAt\": \(Self.written)",
                                  with: "\"generatedAt\": \(Self.now + 1)")
        try Data(later.utf8).write(to: file)
        XCTAssertEqual(try store.load().unread.chats, 5)
    }
}
