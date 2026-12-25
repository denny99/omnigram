import XCTest

@testable import NotificationCore

/// Was „Wer ist da“, „Netze“, „Spieltisch“ und „Zuhause“ zeigen.
final class HomeWidgetSectionsTests: XCTestCase {

    private let german = Locale(identifier: "de")
    private let english = Locale(identifier: "en_US")

    private func snapshot() throws -> HomeWidgetSnapshot {
        let fixture = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // NotificationCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // NotificationServiceTests
            .deletingLastPathComponent()  // ios
            .deletingLastPathComponent()
            .appendingPathComponent("test/fixtures/home_widgets/snapshot_v1.json")
        return try JSONDecoder().decode(HomeWidgetSnapshot.self, from: Data(contentsOf: fixture))
    }

    func testUpdatedNamesTheDayOnlyWhenItIsNotToday() throws {
        let strings = try snapshot().strings
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))
        // 25.12.2025, 21:00 in Berlin.
        let time = 1_766_692_800_000
        func updated(hours: Double, _ locale: Locale) -> String {
            let now = Date(timeIntervalSince1970: Double(time) / 1000 + hours * 3600)
            return strings.updated(time, now: now, locale: locale, calendar: calendar)
                .replacingOccurrences(of: "\u{202F}", with: " ")
        }
        XCTAssertEqual(updated(hours: 2, german), "Stand 21:00")
        XCTAssertEqual(updated(hours: 2, english), "Stand 9:00 PM")
        XCTAssertEqual(updated(hours: 4, german), "Stand 25. Dez., 21:00")
    }

    func testShowsPlayersBeforeChannels() throws {
        var gaming = try XCTUnwrap(snapshot().gaming)
        XCTAssertEqual(
            gaming.present.map(\.id),
            ["omnigram|!steam-robin:example.org", "omnigram|!ts-taverne:example.org"]
        )
        // Auch der Kanal, nicht `ts3server://`.
        XCTAssertEqual(Set(gaming.present.map(\.url.scheme)), ["com.deltastone.chat-dev"])
        gaming.voice[0].people = []
        gaming.friends[0].game = nil
        XCTAssertTrue(gaming.present.isEmpty)
    }

    func testNetworksByUrgency() throws {
        var networks = try snapshot().networks
        XCTAssertEqual(
            networks.byUrgency.map(\.id), ["signal", "googlechat", "whatsapp", "discord"]
        )
        XCTAssertEqual(networks.summary?.state, .disconnected)
        XCTAssertEqual(networks.summary?.titles, ["Signal"])
        XCTAssertEqual(networks.checkedAt, 1_766_692_500_000)

        networks[1].state = .connected
        XCTAssertEqual(networks.summary?.state, .unknown)
        XCTAssertEqual(networks.summary?.titles, ["Google Chat"])
        networks[3].state = .connected
        XCTAssertEqual(networks.summary?.state, .connected)
        XCTAssertNil([HomeWidgetSnapshot.Network]().summary)
    }

    func testTableActivities() throws {
        let snapshot = try snapshot()
        let strings = snapshot.strings
        var table = try XCTUnwrap(snapshot.table)
        XCTAssertEqual(
            table.activities(strings),
            [.turn(who: "Brór", ask: "Wahrnehmung"), .busy("Spielleitung denkt nach …")]
        )
        XCTAssertEqual(table.activities(strings).first?.text(strings), "Brór ist dran")
        XCTAssertEqual(table.heroes.map(\.isLow), [false, true, false])

        table.doing = "etwas Neues"
        table.spotlight = nil
        XCTAssertEqual(table.activities(strings), [])
        table.paused = true
        XCTAssertEqual(table.activities(strings), [.paused])
    }

    func testTableHeadline() throws {
        let snapshot = try snapshot()
        let strings = snapshot.strings
        XCTAssertEqual(
            snapshot.tables.map { $0.headline(strings)?.text(strings) },
            [
                "Brór ist dran · Wahrnehmung", "Ihr habt die Wahl",
                "Im Rückspiegel geht ein Licht an.",
            ]
        )
        var table = snapshot.tables[2]
        table.line = nil
        XCTAssertEqual(table.headline(strings), .scene("Meile 47"))
        table.scene = nil
        XCTAssertNil(table.headline(strings))
        // Bei `names` ist der Text weg, das Angebot wartet trotzdem.
        table.offer = .init(options: [])
        XCTAssertEqual(table.headline(strings), .offer)
    }

    func testHouseValues() throws {
        let snapshot = try snapshot()
        let status = try XCTUnwrap(snapshot.home?.status)
        func lines(_ status: HomeWidgetSnapshot.Home.Status, _ locale: Locale) -> [String] {
            status.values(snapshot.strings, locale: locale).map { "\($0.label): \($0.value)" }
                .map { $0.replacingOccurrences(of: "\u{A0}", with: " ") }
        }
        XCTAssertEqual(
            lines(status, german),
            [
                "PV: 3,2 kW", "Speicher: 87 %", "Lichter an: 2", "Offen: 1",
                "Wohnzimmer: 21,5 / 22 °C", "Von außen erreichbar: 1",
            ]
        )
        XCTAssertEqual(lines(status, english)[0], "PV: 3.2 kW")

        let quiet = HomeWidgetSnapshot.Home.Status(
            updatedAt: 0, pvWatts: nil, batteryPercent: nil, lightsOn: [], coversOpen: [],
            climate: [.init(name: "Bad", current: nil, target: 21)], exposed: []
        )
        XCTAssertEqual(lines(quiet, german), ["Lichter an: 0"])
    }

    func testPower() {
        let cases = [(0.0, "0 W"), (850.4, "850 W"), (999.6, "1,0 kW"), (12_340, "12,3 kW")]
        for (watts, text) in cases {
            XCTAssertEqual(
                HomeWidgetSnapshot.Home.Status.power(watts, german)
                    .replacingOccurrences(of: "\u{A0}", with: " "), text
            )
        }
    }
}
