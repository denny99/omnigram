import XCTest

@testable import NotificationCore

/// Was die Live Activity „Spieltisch“ zeigt und wann sie kommt und geht.
final class TableActivityTests: XCTestCase {

    private var snapshot = HomeWidgetSnapshot.loggedOut
    private var memory = TableActivityMemory()

    override func setUpWithError() throws {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // NotificationCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // NotificationServiceTests
            .deletingLastPathComponent()  // ios
            .deletingLastPathComponent()
            .appendingPathComponent("test/fixtures/home_widgets/snapshot_v1.json")
        snapshot = try JSONDecoder().decode(
            HomeWidgetSnapshot.self, from: Data(contentsOf: fixture)
        )
        memory = TableActivityMemory()
    }

    // MARK: Inhalt

    func testShowsTurnDoingAndHeroes() throws {
        let state = try XCTUnwrap(TableActivityState(snapshot))
        XCTAssertEqual(state.title, "Das Ödland")
        XCTAssertEqual(state.url, snapshot.table?.url)
        XCTAssertEqual(
            state.lines.map(\.text), ["Brór ist dran · Wahrnehmung", "Spielleitung denkt nach …"]
        )
        // Ohne den Wolf.
        XCTAssertEqual(state.heroes.map(\.name), ["Brór", "Lia"])
        XCTAssertEqual(state.heroes.map(\.value?.value), ["18/22", "4/19"])
        XCTAssertEqual(state.heroes.map(\.value?.low), [false, true])
    }

    func testPauseHidesEverythingElse() throws {
        snapshot.table?.paused = true
        let state = try XCTUnwrap(TableActivityState(snapshot))
        XCTAssertEqual(state.lines.map(\.text), ["Das Spiel ist pausiert"])
    }

    func testKeepsHeroesInDangerInTheirPlace() throws {
        let heroes = (1...6).map { number in
            HomeWidgetSnapshot.Table.Hero(
                name: "Held \(number)", foe: false,
                values: [
                    .init(label: "RK", value: "15", low: false),
                    .init(label: "TP", value: "1/20", low: number == 6),
                ], conditions: []
            )
        }
        snapshot.table?.heroes = heroes
        let state = try XCTUnwrap(TableActivityState(snapshot))
        XCTAssertEqual(state.heroes.map(\.name), ["Held 1", "Held 2", "Held 3", "Held 6"])
        // Das Leben, nicht die Rüstung davor.
        XCTAssertEqual(Set(state.heroes.map(\.value?.label)), ["TP"])
    }

    func testNothingToShow() {
        XCTAssertNil(TableActivityState(.loggedOut))
        var hidden = snapshot
        hidden.privacy = .counts
        XCTAssertNil(TableActivityState(hidden))
        snapshot.table = nil
        XCTAssertNil(TableActivityState(snapshot))
    }

    func testStaysBelowFourKilobytes() throws {
        for text in ["👨‍👩‍👧‍👦", "\"\\", "ä"] {
            let long = String(repeating: text, count: 500)
            let link = try XCTUnwrap(URL(string: "https://example.org/" + String(repeating: "a", count: 5000)))
            snapshot.table = .init(
                title: long, client: "omnigram", roomId: "!tisch:example.org", url: link,
                updatedAt: 0, paused: false, doing: "thinking",
                spotlight: .init(who: long, ask: long),
                heroes: Array(
                    repeating: .init(
                        name: long, foe: false,
                        values: [.init(label: long, value: long, low: true)], conditions: [long]
                    ), count: 8
                )
            )
            snapshot.strings.values["doing.thinking"] = long
            let state = try XCTUnwrap(TableActivityState(snapshot))
            let data = try JSONEncoder().encode(state)
            XCTAssertLessThan(data.count, 4000, text)
            XCTAssertEqual(try JSONDecoder().decode(TableActivityState.self, from: data), state)
        }
    }

    // MARK: Kommen und Gehen

    /// Ein Lauf `minutes` nach der letzten Nachricht am Tisch.
    private func step(
        _ presence: TableActivityPresence, minutes: Double = 1, isAllowed: Bool = true,
        isForeground: Bool = true
    ) -> TableActivityStep {
        let played = snapshot.table?.updatedAt ?? 1_766_692_740_000
        return memory.step(
            snapshot, presence: presence, isAllowed: isAllowed, isForeground: isForeground,
            now: Date(timeIntervalSince1970: Double(played) / 1000 + minutes * 60)
        )
    }

    private func show(line: UInt = #line) throws -> TableActivityStep {
        let table = try XCTUnwrap(snapshot.table, line: line)
        return .show(
            try XCTUnwrap(TableActivityState(snapshot), line: line),
            staleAt: Date(timeIntervalSince1970: Double(table.updatedAt) / 1000 + 15 * 60)
        )
    }

    private func pause(hours: Double) {
        snapshot.table?.updatedAt += Int(hours * 3_600_000)
    }

    func testStartsOnlyWhenFreshAllowedAndInFront() throws {
        XCTAssertEqual(step(.none, minutes: 16), .nothing)
        XCTAssertEqual(step(.none, isForeground: false), .nothing)
        XCTAssertEqual(step(.none, isAllowed: false), .nothing)
        XCTAssertFalse(memory.isRunning)
        XCTAssertEqual(step(.none, minutes: 15), try show())
        XCTAssertTrue(memory.isRunning)
    }

    func testUpdatesInBackgroundAndEndsAfterAnHour() throws {
        XCTAssertEqual(step(.running, minutes: 59, isForeground: false), try show())
        XCTAssertEqual(step(.running, minutes: 60), .end)
        XCTAssertFalse(memory.isRunning)
        // Von der App beendet, nicht weggewischt.
        pause(hours: 1.5)
        XCTAssertEqual(step(.none), try show())
    }

    func testEndsWithoutTableOrPermission() {
        XCTAssertEqual(step(.running, isAllowed: false), .end)
        snapshot.privacy = .counts
        XCTAssertEqual(step(.running), .end)
        XCTAssertEqual(step(.ended), .end)
        XCTAssertEqual(step(.none), .nothing)
        snapshot = .loggedOut
        XCTAssertEqual(step(.running), .end)
    }

    func testDismissedForThisEvening() throws {
        XCTAssertEqual(step(.none), try show())
        // Weggewischt, während die App lief oder auch nicht.
        XCTAssertEqual(step(.none), .nothing)
        XCTAssertTrue(memory.isDismissed)
        // Eine Pause unter drei Stunden gehört zum selben Abend.
        pause(hours: 2.9)
        XCTAssertEqual(step(.none), .nothing)
        pause(hours: 2.9)
        XCTAssertEqual(step(.none), .nothing)
        pause(hours: 3)
        XCTAssertEqual(step(.none), try show())
    }

    func testDismissedSurvivesHiddenTable() throws {
        XCTAssertEqual(step(.none), try show())
        XCTAssertEqual(step(.none), .nothing)
        let table = snapshot.table
        snapshot.table = nil
        XCTAssertEqual(step(.none), .nothing)
        snapshot.table = table
        XCTAssertEqual(step(.none), .nothing)
    }

    func testDismissedTheNextDay() throws {
        XCTAssertEqual(step(.none), try show())
        // Erst am nächsten Abend läuft die App wieder.
        pause(hours: 20)
        XCTAssertEqual(step(.none), try show())
    }

    func testOtherReasonsAreNoDismissal() throws {
        // Der Start schlug fehl.
        XCTAssertEqual(step(.none), try show())
        memory.failed()
        XCTAssertEqual(step(.none), try show())
        // In den Einstellungen abgeschaltet und wieder an.
        XCTAssertEqual(step(.none, isAllowed: false), .nothing)
        XCTAssertEqual(step(.none), try show())
        // Nach acht Stunden vom System beendet.
        XCTAssertEqual(step(.ended), try show())
        // Kurz nach dem Start der App noch nicht gemeldet, dann doch da.
        XCTAssertEqual(step(.none), .nothing)
        XCTAssertEqual(step(.running), try show())
        XCTAssertFalse(memory.isDismissed)
    }

    func testMemorySurvivesARestart() throws {
        _ = step(.none)
        let data = try JSONEncoder().encode(memory)
        XCTAssertEqual(try JSONDecoder().decode(TableActivityMemory.self, from: data), memory)
    }

    /// Was verlangt wird, darf ein langer Name nicht verdrängen.
    func testLongNameLeavesRoomForTheRequest() {
        let strings = HomeWidgetStrings(values: ["turn": "{name} ist dran"])
        func line(_ who: String, _ ask: String?) -> String {
            HomeWidgetSnapshot.Table.Activity.turn(who: who, ask: ask).line(strings)
        }
        XCTAssertEqual(line("Brór", "Wahrnehmung"), "Brór ist dran · Wahrnehmung")
        XCTAssertEqual(
            line("Bartholomäus der Schweigsame", "Rettungswurf"),
            "Bartholomäus ist dran · Rettungswurf")
        XCTAssertEqual(
            line("Bartholomäus der Schweigsame", nil), "Bartholomäus der Schweigsame ist dran")
    }
}
