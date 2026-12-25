import XCTest

@testable import NotificationCore

/// Nachträge der Extension: schreiben und so lesen, wie das Widget es tut.
final class HomeWidgetPushWriterTests: XCTestCase {

    private var folder: URL!
    private var store: HomeWidgetStore { HomeWidgetStore(directory: folder) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("home-widget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func writeSnapshot(privacy: String = "full") throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test/fixtures/home_widgets/snapshot_v1.json")
        var json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(contentsOf: fixture)) as? [String: Any]
        )
        json["privacy"] = privacy
        try JSONSerialization.data(withJSONObject: json)
            .write(to: folder.appendingPathComponent("snapshot.json"))
    }

    private func push(
        room: String = "!wa-mara:example.org", content: [String: Any] = [:],
        preview: String? = "Machst\n du auf?"
    ) throws -> HomeWidgetPush {
        try XCTUnwrap(
            HomeWidgetPush(
                client: "omnigram", roomId: room,
                event: ["origin_server_ts": 1_766_692_900_000], content: content,
                title: "Mara Beispiel", preview: preview
            )
        )
    }

    private func row(_ title: String) throws -> HomeWidgetSnapshot.Row {
        try XCTUnwrap(store.load().chats.first { $0.title == title })
    }

    func testWidgetShowsTheNewMessageOnce() throws {
        try writeSnapshot()
        XCTAssertTrue(try store.add(push(), eventId: "$a/b"))
        XCTAssertTrue(try store.add(push(), eventId: "$a/b"))
        let mara = try row("Mara Beispiel")
        XCTAssertEqual(mara.preview, "Machst du auf?")
        XCTAssertEqual(mara.unread, 3)
    }

    func testNothingSecretReachesTheFile() throws {
        func files() throws -> String {
            try FileManager.default
                .contentsOfDirectory(at: folder.appendingPathComponent("pushes"), includingPropertiesForKeys: nil)
                .map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        }
        try writeSnapshot()
        // Selbstlöschender Chat, unbekannter Raum, „Nach dem Lesen löschen“.
        try store.add(push(room: "!signal-kim:example.org", preview: "geheim"), eventId: "$1")
        try store.add(push(room: "!fremd:example.org", preview: "geheim"), eventId: "$2")
        try store.add(
            push(content: ["com.deltastone.delete_on_read": true], preview: "geheim"), eventId: "$3")
        XCTAssertFalse(try files().contains("geheim"))

        try writeSnapshot(privacy: "counts")
        try store.add(push(preview: "geheim"), eventId: "$4")
        let last = try String(
            contentsOf: folder.appendingPathComponent("pushes/\(Data("$4".utf8).base64EncodedString()).json"),
            encoding: .utf8)
        XCTAssertFalse(last.contains("geheim") || last.contains("Mara"))
    }

    /// Die Vorschau ist gekürzt, das Kennzeichen am Ende fehlt darin.
    func testLongOfferIsStillAnOffer() throws {
        try writeSnapshot()
        let body = String(repeating: "Lange Frage. ", count: 20)
            + "\n1. Rennen\n2. Warten\n(Zahl oder eigene Worte)"
        let push = try push(
            room: "!roadtrip:example.org", content: ["msgtype": "m.text", "body": body],
            preview: "SL: \(body)")
        XCTAssertTrue(push.isText && push.isOffer)
        try store.add(push, eventId: "$o")
        let table = try XCTUnwrap(store.load().tables.first { $0.title == "Roadtrip-Horror" })
        XCTAssertNotNil(table.offer)
    }

    func testEditsAreNoNewMessage() {
        XCTAssertNil(
            HomeWidgetPush(
                client: "omnigram", roomId: "!a:x", event: ["origin_server_ts": 1],
                content: ["m.relates_to": ["rel_type": "m.replace", "event_id": "$x"]],
                title: "Mara", preview: "* neu"
            )
        )
    }

    func testWithoutSnapshotNothingIsWritten() throws {
        XCTAssertFalse(try store.add(push(), eventId: "$a"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
