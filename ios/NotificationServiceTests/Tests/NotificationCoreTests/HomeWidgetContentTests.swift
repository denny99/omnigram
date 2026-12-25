import XCTest

@testable import NotificationCore

/// Was die Widgets nach ihrer Einstellung zeigen: Filter, Auswahl, Geburtstage
/// und Würfel.
final class HomeWidgetContentTests: XCTestCase {

    private static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // NotificationCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // NotificationServiceTests
        .deletingLastPathComponent()  // ios
        .deletingLastPathComponent()
        .appendingPathComponent("test/fixtures/home_widgets/snapshot_v1.json")

    private func snapshot() throws -> HomeWidgetSnapshot {
        try JSONDecoder().decode(
            HomeWidgetSnapshot.self, from: Data(contentsOf: Self.fixture)
        )
    }

    private func push(_ room: String, minutes: Int = 5) -> HomeWidgetPush {
        HomeWidgetPush(
            client: "omnigram", roomId: room, time: 1_766_692_800_000 + minutes * 60_000,
            title: "Neu", preview: nil
        )
    }

    // MARK: Filter

    func testFiltersChats() throws {
        let snapshot = try snapshot()

        let all = snapshot.chats(in: "all")
        XCTAssertEqual(all.title, "Chats")
        XCTAssertEqual(all.chats.count, 8)
        XCTAssertEqual(all.unread, 5)

        let unread = snapshot.chats(in: "unread")
        XCTAssertEqual(unread.title, "Ungelesen")
        XCTAssertEqual(
            unread.chats.map(\.title),
            ["Mara Beispiel", "Claude · messenger", "Familie Beispiel", "Kim", "Rechnung Dezember"]
        )
        XCTAssertEqual(unread.unread, 5)
        XCTAssertEqual(unread.emptyText, .allRead)

        let mail = snapshot.chats(in: "mail:post@example.org")
        XCTAssertEqual(mail.title, "post@example.org")
        XCTAssertEqual(mail.chats.map(\.title), ["Rechnung Dezember"])
        XCTAssertEqual(mail.unread, 1)
        XCTAssertEqual(mail.emptyText, .noChats)
        XCTAssertEqual([all, unread, mail].map(\.isPrivate), [false, false, true])

        let family = snapshot.chats(in: "space:omnigram|!familie:example.org")
        XCTAssertEqual(family.chats.map(\.title), ["Mara Beispiel", "Familie Beispiel"])
        XCTAssertEqual(family.unread, 2)
    }

    func testMissingFilterMeansAll() throws {
        let snapshot = try snapshot()
        for id in [nil, "space:omnigram|!weg:example.org"] {
            let chats = snapshot.chats(in: id)
            XCTAssertEqual(chats.filter, "all")
            XCTAssertEqual(chats.title, "Chats")
            XCTAssertEqual(chats.chats.count, 8)
        }
    }

    /// Der Push erhöht den Zähler der Zeile, aber stumme Chats zählt die App
    /// nicht als ungelesen.
    func testMutedPushCountsNowhere() throws {
        let muted = try snapshot().merging([push("!stumm:example.org")])
        XCTAssertEqual(muted.unread.chats, 5)
        XCTAssertEqual(muted.chats.first?.unread, 1)
        XCTAssertEqual(muted.chats.first?.countsAsUnread, false)
        XCTAssertEqual(muted.chats(in: "unread").chats.count, 6)
        XCTAssertEqual(muted.chats(in: "unread").unread, 5)
    }

    func testSpaceCountsPushes() throws {
        var snapshot = try snapshot()
        snapshot.chats[0].unread = 0
        snapshot.chats[2].unread = 0
        let space = HomeWidgetSnapshot.Space(
            id: "omnigram|!familie:example.org", client: "omnigram", title: "Familie", unread: 0,
            avatar: .init(file: nil, initials: "F", tint: nil), url: HomeWidgetLink.chats
        )
        snapshot.spaces = [space]
        XCTAssertEqual(snapshot.unread(in: space), 0)

        let pushed = snapshot.merging([push("!gruppe:example.org")])
        XCTAssertEqual(pushed.unread(in: pushed.spaces[0]), 1)
        XCTAssertEqual(pushed.chats(in: "space:\(space.id)").unread, 1)
    }

    func testOnlyUnreadChat() throws {
        var snapshot = try snapshot()
        XCTAssertNil(snapshot.onlyUnreadChat)
        for index in snapshot.chats.indices where index != 2 { snapshot.chats[index].unread = 0 }
        snapshot.unread.chats = 1
        XCTAssertEqual(snapshot.onlyUnreadChat?.title, "Familie Beispiel")
        // Ohne Namen (`counts`) gibt es keine Zeile dazu.
        snapshot.chats = []
        XCTAssertNil(snapshot.onlyUnreadChat)
    }

    /// Von Hand als ungelesen markiert: Die App zählt auch einen stummen Chat.
    func testMutedChatMarkedAsUnread() throws {
        var snapshot = try snapshot()
        for index in snapshot.chats.indices {
            snapshot.chats[index].unread = snapshot.chats[index].muted ? 1 : 0
        }
        snapshot.unread.chats = 1
        XCTAssertEqual(snapshot.onlyUnreadChat?.title, "Nachbarschaft")
        XCTAssertEqual(snapshot.topUnread(3).map(\.title), ["Nachbarschaft"])

        // Ein Push in einen stummen Chat neben dem einen ungelesenen.
        snapshot.chats[0].unread = 1
        XCTAssertEqual(snapshot.onlyUnreadChat?.title, "Mara Beispiel")
        XCTAssertEqual(snapshot.topUnread(3).map(\.title), ["Mara Beispiel"])
    }

    // MARK: Auswahl

    func testSelectedPeopleKeepTheirPlace() throws {
        let snapshot = try snapshot()
        let mara = snapshot.people[0].id
        let kim = snapshot.people[2].id
        XCTAssertEqual(
            snapshot.people([], first: 2).map(\.title), ["Mara Beispiel", "Jonas"]
        )
        XCTAssertEqual(
            snapshot.people([kim, "omnigram|weg", mara, kim], first: 8).map(\.title),
            ["Kim", "Mara Beispiel"]
        )
        // Niemand rückt nach, auch wenn alle weg sind.
        XCTAssertTrue(snapshot.people(["omnigram|weg"], first: 8).isEmpty)
        // Klein zeigt nur die erste gewählte Person, auch wenn sie fehlt.
        XCTAssertTrue(snapshot.people(["omnigram|weg", mara], first: 1).isEmpty)
    }

    func testSelectedPersonOutsideThePeopleList() throws {
        var snapshot = try snapshot()
        let jonas = snapshot.people[1].id
        snapshot.people = []
        XCTAssertEqual(snapshot.people([jonas], first: 8).map(\.title), ["Jonas"])
    }

    func testSelectedSpaces() throws {
        let snapshot = try snapshot()
        XCTAssertEqual(snapshot.spaces([], first: 8).map(\.title), ["Familie", "Verein"])
        XCTAssertEqual(
            snapshot.spaces(["omnigram|!verein:example.org", "weg"], first: 8).map(\.title),
            ["Verein"]
        )
    }

    // MARK: Geburtstage

    private static let berlin: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        Self.berlin.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func next(
        _ month: Int, _ day: Int, born year: Int? = nil, now: Date
    ) -> HomeWidgetNextBirthday? {
        HomeWidgetNextBirthday(
            .init(
                title: "", month: month, day: day, year: year,
                avatar: .init(file: nil, initials: "", tint: nil), url: HomeWidgetLink.chats
            ),
            now: now, calendar: Self.berlin
        )
    }

    func testNextBirthday() {
        let now = day(2025, 12, 25, 21)
        XCTAssertEqual(next(12, 27, born: 1990, now: now)?.days, 2)
        XCTAssertEqual(next(12, 27, born: 1990, now: now)?.age, 35)
        XCTAssertEqual(next(12, 25, born: 1990, now: now)?.days, 0)
        XCTAssertEqual(next(12, 25, born: 1990, now: now)?.age, 35)
        // Gestern: nächstes Jahr, und dann ein Jahr älter.
        XCTAssertEqual(next(12, 24, born: 1990, now: now)?.days, 364)
        XCTAssertEqual(next(12, 24, born: 1990, now: now)?.age, 36)
        XCTAssertEqual(next(1, 1, now: now)?.date, day(2026, 1, 1))
        XCTAssertNil(next(1, 1, now: now)?.age)
        // Kaputte Angaben: kein Alter, kein Eintrag.
        XCTAssertNil(next(12, 27, born: 2030, now: now)?.age)
        XCTAssertNil(next(13, 1, now: now))
        XCTAssertNil(next(1, 0, now: now))
    }

    func testLeapDay() {
        XCTAssertEqual(next(2, 29, now: day(2027, 1, 1))?.date, day(2027, 2, 28))
        XCTAssertEqual(next(2, 29, now: day(2027, 2, 28, 23))?.days, 0)
        XCTAssertEqual(next(2, 29, now: day(2027, 3, 1))?.date, day(2028, 2, 29))
        XCTAssertEqual(next(2, 29, now: day(2028, 2, 28))?.days, 1)
        XCTAssertEqual(next(2, 28, now: day(2028, 2, 29))?.date, day(2029, 2, 28))
    }

    /// Über die Zeitumstellung sind es 23 oder 25 Stunden je Tag.
    func testDaysAcrossClockChange() {
        XCTAssertEqual(next(3, 30, now: day(2025, 3, 29, 23))?.days, 1)
        XCTAssertEqual(next(3, 31, now: day(2025, 3, 29, 23))?.days, 2)
        XCTAssertEqual(next(10, 27, now: day(2025, 10, 25, 23))?.days, 2)
        XCTAssertEqual(
            Self.berlin.nextMidnight(after: day(2025, 3, 30, 1)), day(2025, 3, 31)
        )
    }

    func testRelativeDay() {
        let now = day(2025, 12, 25, 21)
        let german = Locale(identifier: "de")
        XCTAssertEqual(next(12, 25, now: now)?.relativeDay(german), "heute")
        XCTAssertEqual(next(12, 26, now: now)?.relativeDay(german), "morgen")
        XCTAssertEqual(next(12, 28, now: now)?.relativeDay(german), "in 3 Tagen")
        XCTAssertEqual(next(12, 28, now: now)?.relativeDay(Locale(identifier: "en")), "in 3 days")

        let strings = HomeWidgetStrings(values: ["turnsAge": "wird {age}"])
        XCTAssertEqual(
            next(12, 28, born: 1990, now: now)?.summary(strings, locale: german),
            "in 3 Tagen · wird 35"
        )
        XCTAssertEqual(next(12, 28, now: now)?.summary(strings, locale: german), "in 3 Tagen")
    }

    /// Der Snapshot ist Tage alt: Vorbei rückt ans Ende.
    func testSortsAgainAfterABirthday() throws {
        let snapshot = try snapshot()
        XCTAssertEqual(
            snapshot.nextBirthdays(at: day(2025, 12, 27, 12), calendar: Self.berlin).map(\.days),
            [0, 63]
        )
        let later = snapshot.nextBirthdays(at: day(2025, 12, 28), calendar: Self.berlin)
        XCTAssertEqual(later.map(\.birthday.title), ["Mara Beispiel", "Jonas"])
        XCTAssertEqual(later.last?.age, 36)
    }

    // MARK: Würfel

    func testRollsStayInRangeAndAreKeptPerDie() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HomeWidgetDiceStore(defaults: defaults)
        let d4 = HomeWidgetDie(sides: 4)
        let d20 = HomeWidgetDie(sides: 20)
        XCTAssertNil(store.last(d4))

        var seen = Set<Int>()
        for count in 1...200 {
            let roll = store.roll(d4)
            XCTAssertEqual(roll.count, count)
            seen.insert(roll.value)
        }
        XCTAssertEqual(seen, [1, 2, 3, 4])
        XCTAssertEqual(store.last(d4)?.count, 200)
        XCTAssertNil(store.last(d20))
    }

    func testOnlyTheD20HighlightsItsEnds() {
        let d20 = HomeWidgetDie(sides: 20)
        XCTAssertEqual([20, 19, 2, 1].map(d20.outcome), [.highest, .normal, .normal, .lowest])
        XCTAssertEqual([6, 1].map(HomeWidgetDie(sides: 6).outcome), [.normal, .normal])
    }

    // MARK: Spieltisch

    func testChoosesTables() throws {
        /// Titel, bei der Übersicht mehrere, `nil` für eine verschwundene Runde.
        func titles(
            _ snapshot: HomeWidgetSnapshot, _ selection: String? = nil, minutes: Double = 0
        ) -> [String]? {
            // Minuten nach der letzten Nachricht am neuesten Tisch.
            let now = Date(timeIntervalSince1970: 1_766_692_740 + minutes * 60)
            return switch snapshot.tables(selection, now: now) {
            case .none: []
            case .gone: nil
            case .one(let table): [table.title]
            case .all(let tables): tables.map(\.title)
            }
        }
        let snapshot = try snapshot()
        let all = ["Das Ödland", "Der Coup", "Roadtrip-Horror"]

        // Am Spielabend der Tisch, danach alle Runden.
        XCTAssertEqual(titles(snapshot, minutes: 60), ["Das Ödland"])
        XCTAssertEqual(titles(snapshot, minutes: 60.1), all)
        for selection in [nil, "all"] {
            XCTAssertEqual(titles(snapshot, selection), ["Das Ödland"])
            XCTAssertEqual(titles(snapshot, selection, minutes: 90), all)
        }

        // Ein leerer Tisch und eine fremde Gruppe sind kein Spielabend.
        var idle = snapshot
        idle.tables[0].heroes = []
        XCTAssertEqual(titles(idle), ["Das Ödland"])
        idle.tables[0].spotlight = nil
        XCTAssertEqual(titles(idle), all)

        // Schreibt jemand in einer anderen Runde, bleibt der Spielabend stehen.
        var busy = snapshot
        busy.tables[1].updatedAt += 30 * 60_000
        busy.tables = busy.tables.newestFirst(by: \.updatedAt)
        XCTAssertEqual(busy.tables.first?.title, "Der Coup")
        XCTAssertEqual(titles(busy, minutes: 60), ["Das Ödland"])
        XCTAssertEqual(titles(busy, minutes: 61), ["Der Coup", "Das Ödland", "Roadtrip-Horror"])
        // Laufen zwei, gilt der neuere.
        var second = busy.tables[1]
        second.updatedAt += 60_000
        busy.tables = (busy.tables + [second]).newestFirst(by: \.updatedAt)
        XCTAssertEqual(
            busy.eveningEnds(after: Date(timeIntervalSince1970: 1_766_692_800)),
            Date(timeIntervalSince1970: 1_766_692_800 + 3600)
        )
        guard case .one(let table) = busy.tables(nil, now: Date(timeIntervalSince1970: 1_766_692_800))
        else { return XCTFail("kein Spielabend") }
        XCTAssertEqual(table.updatedAt, second.updatedAt)
        XCTAssertNil(busy.eveningEnds(after: Date(timeIntervalSince1970: 1_766_700_000)))

        // Eine gewählte Runde wird nie durch eine andere ersetzt.
        XCTAssertEqual(titles(snapshot, "omnigram|!coup:example.org"), ["Der Coup"])
        XCTAssertNil(titles(snapshot, "omnigram|!weg:example.org"))
        var one = snapshot
        one.tables = [snapshot.tables[2]]
        XCTAssertEqual(titles(one, minutes: 90), ["Roadtrip-Horror"])
        XCTAssertNil(titles(one, "omnigram|!coup:example.org"))
        one.tables = []
        XCTAssertEqual(titles(one), [])
        XCTAssertNil(titles(one, "omnigram|!coup:example.org"))
    }

    // MARK: Steuerelement „Chat mit …“

    func testShortcutToPerson() throws {
        let snapshot = try snapshot()
        let person = try XCTUnwrap(snapshot.people.first)
        XCTAssertEqual(
            snapshot.shortcut(to: person.id), .init(name: person.title, url: person.url)
        )
        // Ohne Namen in die Chatliste: niemand gewählt, nicht mehr da,
        // ausgeblendet oder abgemeldet.
        let chats = HomeWidgetSnapshot.Shortcut(name: nil, url: HomeWidgetLink.chats)
        XCTAssertEqual(snapshot.shortcut(to: nil), chats)
        XCTAssertEqual(snapshot.shortcut(to: "omnigram|weg"), chats)
        XCTAssertEqual(HomeWidgetSnapshot.loggedOut.shortcut(to: person.id), chats)
        var hidden = snapshot
        hidden.privacy = .counts
        XCTAssertEqual(hidden.shortcut(to: person.id), chats)
    }
}
