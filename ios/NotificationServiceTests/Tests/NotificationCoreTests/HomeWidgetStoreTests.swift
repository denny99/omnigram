import XCTest

@testable import NotificationCore

/// Dieselben Beispieldateien wie in Dart und Kotlin (docs/HOME_WIDGETS.md).
final class HomeWidgetStoreTests: XCTestCase {

    private struct Expected: Decodable {
        struct Unread: Decodable {
            let chats: Int
            let mentions: Int
        }
        struct Row: Decodable {
            let unread: Int
            let preview: String?
            let time: Int
        }
        let unread: Unread
        let order: [String]
        let rows: [String: Row]
        let people: [String]
        let spaces: [String: Int]
        let tables: [Table]
        let tableUpdatedAt: Int

        /// `[title, updatedAt, unread, line, offer]`
        struct Table: Decodable, Equatable {
            let title: String
            let updatedAt: Int
            let unread: Int
            let line: String?
            let isOffer: Bool

            init(_ table: HomeWidgetSnapshot.Table) {
                title = table.title
                updatedAt = table.updatedAt
                unread = table.unread
                line = table.line
                isOffer = table.offer != nil
            }

            init(from decoder: Decoder) throws {
                var values = try decoder.unkeyedContainer()
                title = try values.decode(String.self)
                updatedAt = try values.decode(Int.self)
                unread = try values.decode(Int.self)
                line = try values.decodeIfPresent(String.self)
                isOffer = try values.decode(Bool.self)
            }
        }
    }

    private struct PushFixture: Decodable {
        let pushes: [HomeWidgetPush]
        let expected: Expected
    }

    private static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // NotificationCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // NotificationServiceTests
        .deletingLastPathComponent()  // ios
        .deletingLastPathComponent()
        .appendingPathComponent("test/fixtures/home_widgets")

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Self.fixtures.appendingPathComponent(name))
    }

    private func snapshot(
        _ change: (inout [String: Any]) -> Void = { _ in }
    ) throws -> HomeWidgetSnapshot {
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: fixture("snapshot_v1.json")) as? [String: Any]
        )
        change(&json)
        return try decode(json)
    }

    private func decode(_ json: [String: Any]) throws -> HomeWidgetSnapshot {
        try JSONDecoder().decode(
            HomeWidgetSnapshot.self, from: JSONSerialization.data(withJSONObject: json)
        )
    }

    // MARK: Lesen

    func testReadsEverySection() throws {
        let snapshot = try snapshot()
        XCTAssertEqual(snapshot.state, .ready)
        XCTAssertEqual(snapshot.privacy, .full)
        XCTAssertEqual(snapshot.locale, "de")
        XCTAssertEqual(snapshot.generatedAt, 1_766_692_800_000)
        XCTAssertEqual(snapshot.unread.chats, 5)
        XCTAssertEqual(snapshot.unread.rooms.count, 6)
        XCTAssertEqual(snapshot.filters.map(\.id).prefix(3), ["all", "unread", "mail"])
        XCTAssertEqual(snapshot.chats.count, 8)
        XCTAssertEqual(snapshot.people.count, 4)
        XCTAssertFalse(snapshot.spaces.isEmpty)
        XCTAssertFalse(snapshot.birthdays.isEmpty)
        XCTAssertEqual(
            snapshot.networks.map(\.state), [.connected, .disconnected, .connected, .unknown]
        )
        XCTAssertNotNil(snapshot.reminder)

        let mara = try XCTUnwrap(snapshot.chats.first)
        XCTAssertEqual(mara.title, "Mara Beispiel")
        XCTAssertEqual(mara.roomIds, ["!wa-mara:example.org", "!signal-mara:example.org"])
        XCTAssertEqual(mara.avatar.file, "mara.png")
        XCTAssertEqual(mara.avatar.tint?.background, HomeWidgetColor(hex: "#D6E3FF"))
        XCTAssertEqual(
            mara.url, HomeWidgetLink.room("!wa-mara:example.org", client: "omnigram")
        )

        XCTAssertEqual(snapshot.gaming?.friends.map(\.game), ["Counter-Strike 2", nil])
        XCTAssertEqual(snapshot.gaming?.voice.first?.joinUrl?.scheme, "ts3server")
        XCTAssertEqual(snapshot.table?.spotlight?.who, "Brór")
        XCTAssertEqual(snapshot.table?.heroes.map(\.foe), [false, false, true])
        XCTAssertEqual(snapshot.table?.heroes[1].values.first?.low, true)
        XCTAssertEqual(snapshot.tables.map(\.title), ["Das Ödland", "Der Coup", "Roadtrip-Horror"])
        XCTAssertEqual(snapshot.tables.map(\.kind), [.stage, .chat, .chat])
        XCTAssertEqual(snapshot.tables.map(\.unread), [0, 2, 0])
        XCTAssertEqual(snapshot.tables[1].scene, "Die Tiefgarage")
        XCTAssertEqual(snapshot.tables[1].line, "Der Wachmann dreht sich um. Was tut ihr?")
        XCTAssertEqual(
            snapshot.tables[1].offer?.options,
            ["Ablenken", "Zum Aufzug rennen", "Den Alarm auslösen"]
        )
        XCTAssertNil(snapshot.tables[2].offer)
        XCTAssertEqual(snapshot.home?.notice?.text, "Backup: Restic fertig")
        XCTAssertEqual(snapshot.home?.status?.pvWatts, 3240)
        XCTAssertEqual(snapshot.home?.status?.climate.first?.current, 21.5)
    }

    /// Fängt Tippfehler in den Schlüsseln ab.
    func testKnowsEveryStringAndColor() throws {
        let snapshot = try snapshot()
        XCTAssertEqual(
            Set(HomeWidgetStrings.Key.allCases.map(\.rawValue)),
            Set(snapshot.strings.values.keys.filter { !$0.hasPrefix("doing.") })
        )
        XCTAssertEqual(snapshot.strings.doing("thinking"), "Spielleitung denkt nach …")
        for role in HomeWidgetColors.Role.allCases {
            XCTAssertNotNil(snapshot.colors.color(role, dark: false), role.rawValue)
            XCTAssertNotNil(snapshot.colors.color(role, dark: true), role.rawValue)
        }
    }

    func testToleratesMissingUnknownAndBroken() throws {
        let sparse = try decode(["version": 1, "state": "ready", "neu": ["a": 1]])
        XCTAssertEqual(sparse.state, .ready)
        XCTAssertTrue(sparse.chats.isEmpty)
        XCTAssertNil(sparse.home)
        // Ohne lesbaren Stand gilt der strengste.
        XCTAssertEqual(sparse.privacy, .counts)

        let broken = try snapshot { json in
            let chats = json["chats"] as! [Any]
            json["chats"] = [NSNull(), "kaputt", ["id": "ohne Titel"]] + chats
            json["networks"] = "kaputt"
            json["table"] = ["title": 1]
            var strings = json["strings"] as! [String: Any]
            strings["chats"] = NSNull()
            json["strings"] = strings
        }
        XCTAssertEqual(broken.chats.count, 8)
        XCTAssertTrue(broken.networks.isEmpty)
        XCTAssertNil(broken.table)
        XCTAssertEqual(broken.strings[.chats], "")
        XCTAssertEqual(broken.strings[.unread], "Ungelesen")
    }

    /// Bis die App nach einem Update zum ersten Mal läuft.
    func testReadsTheTableOfAnOlderSnapshot() throws {
        let old = try snapshot { json in
            json["tables"] = nil
            var table = json["table"] as! [String: Any]
            for name in ["kind", "unread", "scene", "line", "offer"] { table[name] = nil }
            json["table"] = table
        }
        XCTAssertEqual(old.tables.map(\.title), ["Das Ödland"])
        XCTAssertEqual(old.tables.first?.kind, .stage)
    }

    func testNewerVersionIsLoggedOut() throws {
        let newer = try snapshot { $0["version"] = 2 }
        XCTAssertEqual(newer.state, .loggedOut)
        XCTAssertTrue(newer.chats.isEmpty)
    }

    func testLoggedOutKeepsColorsAndStrings() throws {
        let out = try snapshot { $0["state"] = "loggedOut" }
        XCTAssertEqual(out.state, .loggedOut)
        XCTAssertEqual(out.strings[.loggedOut], "In Omnigram anmelden")
        XCTAssertNotNil(out.colors.color(.background, dark: true))
        XCTAssertTrue(out.chats.isEmpty)
    }

    // MARK: Zusammenführen

    func testMergesLikeTheSharedFixture() throws {
        let file = try JSONDecoder().decode(PushFixture.self, from: fixture("pushes_v1.json"))
        XCTAssertEqual(file.pushes.count, 14)
        let result = try snapshot().merging(file.pushes)

        XCTAssertEqual(result.unread.chats, file.expected.unread.chats)
        XCTAssertEqual(result.unread.mentions, file.expected.unread.mentions)
        XCTAssertEqual(Array(result.chats.map(\.id).prefix(file.expected.order.count)), file.expected.order)
        XCTAssertEqual(result.people.map(\.id), file.expected.people)
        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: result.spaces.map { ($0.id, $0.unread) }),
            file.expected.spaces
        )
        XCTAssertEqual(result.tables.map(Expected.Table.init), file.expected.tables)
        XCTAssertEqual(result.table?.updatedAt, file.expected.tableUpdatedAt)
        XCTAssertEqual(result.table?.unread, 1)
        for (id, expected) in file.expected.rows {
            let row = try XCTUnwrap(result.chats.first { $0.id == id }, id)
            XCTAssertEqual(row.unread, expected.unread, id)
            XCTAssertEqual(row.preview, expected.preview, id)
            XCTAssertEqual(row.time, expected.time, id)
            if let person = result.people.first(where: { $0.id == id }) {
                XCTAssertEqual(person.unread, expected.unread, id)
                XCTAssertEqual(person.preview, expected.preview, id)
            }
        }

        let new = try XCTUnwrap(result.chats.first { $0.id == "omnigram|!neu:example.org" })
        XCTAssertEqual(new.avatar.initials, "NG")
        XCTAssertNil(new.avatar.file)
        XCTAssertEqual(
            new.url.absoluteString,
            "com.deltastone.chat-dev://widget/room?id=%21neu%3Aexample.org&client=omnigram"
        )
    }

    func testMergingTwiceCountsOnce() throws {
        let file = try JSONDecoder().decode(PushFixture.self, from: fixture("pushes_v1.json"))
        let once = try snapshot().merging(file.pushes)
        let twice = once.merging(Array(file.pushes.prefix(4)))
        XCTAssertEqual(twice.unread.chats, once.unread.chats)
        XCTAssertEqual(twice.chats.map(\.unread), once.chats.map(\.unread))
    }

    /// Die neueste Nachricht der Spielleitung zählt, auch wenn danach jemand
    /// anderes schreibt; was die App schon kennt, zählt nicht.
    func testTableKeepsTheLatestLineOfTheGameMaster() throws {
        func push(_ minutes: Int, _ preview: String?) -> HomeWidgetPush {
            HomeWidgetPush(
                client: "omnigram", roomId: "!roadtrip:example.org",
                time: 1_766_674_800_000 + minutes * 60_000, title: "Roadtrip-Horror",
                preview: preview, isText: preview != nil
            )
        }
        let result = try snapshot().merging([
            push(3, "Mia: Ich fahre schneller"), push(2, "SL: Es kommt näher."),
            push(1, "SL: Ein Motor heult auf."), push(0, "SL: kennt die App schon"),
        ])
        let table = try XCTUnwrap(result.tables.last)
        XCTAssertEqual(table.line, "Es kommt näher.")
        XCTAssertEqual(table.unread, 3)
        XCTAssertEqual(table.updatedAt, 1_766_674_800_000 + 180_000)

        // „Eli:“ sagt nur, wer wählt: Dann bleibt der Text davor.
        func offer(_ preview: String) throws -> HomeWidgetSnapshot.Table? {
            try snapshot().merging([
                HomeWidgetPush(
                    client: "omnigram", roomId: "!roadtrip:example.org",
                    time: 1_766_674_800_000 + 60_000, title: "Roadtrip-Horror",
                    preview: preview, isText: true, isOffer: true
                )
            ]).tables.last
        }
        let eli = try offer("SL: Eli: 1. Noch warten 2. Gehen")
        XCTAssertEqual(eli?.line, "Im Rückspiegel geht ein Licht an.")
        XCTAssertNotNil(eli?.offer)
        XCTAssertEqual(try offer("SL: Was tut ihr? 1. Warten")?.line, "Was tut ihr?")

        // Ohne Text bleibt stehen, was zuletzt gesagt wurde.
        let silent = try snapshot().merging([push(1, nil)])
        XCTAssertEqual(silent.tables.last?.line, "Im Rückspiegel geht ein Licht an.")
        XCTAssertEqual(silent.tables.last?.unread, 1)
    }

    func testPrivacyDecidesAboutTitleAndPreview() throws {
        let push = HomeWidgetPush(
            client: "omnigram", roomId: "!wa-mara:example.org", time: 1, title: "Mara",
            preview: "Hallo"
        )
        let full = try push.allowed(by: snapshot())
        XCTAssertEqual([full.title, full.preview], ["Mara", "Hallo"])
        let names = try push.allowed(by: snapshot { $0["privacy"] = "names" })
        XCTAssertEqual([names.title, names.preview], ["Mara", nil])
        for privacy in ["counts", nil] {
            let none = try push.allowed(by: snapshot { $0["privacy"] = privacy })
            XCTAssertEqual([none.title, none.preview], [nil, nil])
        }

        // Selbstlöschend, und ein Raum, den der Snapshot nicht kennt.
        for room in ["!signal-kim:example.org", "!fremd:example.org"] {
            let secret = HomeWidgetPush(
                client: "omnigram", roomId: room, time: 1, title: "?", preview: "geheim"
            )
            XCTAssertNil(try secret.allowed(by: snapshot()).preview, room)
        }
    }

    // MARK: Ablage

    func testLoadsSnapshotAndPushesFromFolder() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HomeWidgetStore(directory: directory)
        XCTAssertEqual(try store.load().state, .loggedOut)

        let pushes = directory.appendingPathComponent("pushes")
        try FileManager.default.createDirectory(at: pushes, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("snapshot.json")
        try fixture("snapshot_v1.json").write(to: file)
        XCTAssertEqual(try store.load().unread.chats, 5)

        let push = """
            {"version": 1, "client": "omnigram", "roomId": "!signal-jonas:example.org",
             "eventId": "$e", "time": 1766692980000, "title": "Jonas", "preview": "Hi"}
            """
        try Data(push.utf8).write(to: pushes.appendingPathComponent("a.json"))
        // Halb geschrieben und kaputt: beides zählt nicht.
        try Data(push.utf8).write(to: pushes.appendingPathComponent("b.json.tmp"))
        try Data("{".utf8).write(to: pushes.appendingPathComponent("c.json"))
        let merged = try store.load()
        XCTAssertEqual(merged.unread.chats, 6)
        XCTAssertEqual(merged.chats.first?.preview, "Hi")
        XCTAssertEqual(merged.chats.first?.unread, 1)

        try Data("{".utf8).write(to: file)
        XCTAssertEqual(try store.load().state, .loggedOut)
    }

    /// Gesperrt nach einem Neustart: nicht mit „abgemeldet“ verwechseln.
    func testUnreadableSnapshotThrows() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        // Ein Ordner statt der Datei lässt sich nicht lesen, ist aber da.
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("snapshot.json"),
            withIntermediateDirectories: true
        )
        XCTAssertThrowsError(try HomeWidgetStore(directory: directory).load())
    }
}
