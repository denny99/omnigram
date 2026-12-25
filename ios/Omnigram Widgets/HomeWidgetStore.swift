//
//  HomeWidgetStore.swift
//  Omnigram Widgets
//
//  Messenger: Liest, was die App für die Homescreen-Widgets in die App Group
//  schreibt, und arbeitet die Nachträge aus Pushes ein. Format und Regeln
//  stehen in docs/HOME_WIDGETS.md; Android macht das Zusammenführen in Dart
//  (lib/home_widgets/home_widget_push.dart). Beide prüft
//  test/fixtures/home_widgets/pushes_v1.json.
//
//  Per Symlink im Swift-Paket ios/NotificationServiceTests, daher nur
//  Foundation.
//

import Foundation

// MARK: - Ablage

struct HomeWidgetStore {

    /// App Group, die App, Extensions und Widgets teilen.
    static let appGroup = "group.com.deltastone.chat-dev"

    /// `<App Group>/widgets`
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    init?() {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroup
        ) else { return nil }
        directory = container.appendingPathComponent("widgets", isDirectory: true)
    }

    func avatar(_ name: String) -> URL {
        directory.appendingPathComponent("avatars").appendingPathComponent(name)
    }

    func logo(_ name: String) -> URL {
        directory.appendingPathComponent("logos").appendingPathComponent(name)
    }

    /// Der Snapshot samt Nachträgen. Ohne Datei „nicht angemeldet“. Wirft, wenn
    /// es die Datei gibt, sie sich aber nicht lesen lässt (nach einem Neustart
    /// vor dem ersten Entsperren): Das heißt nicht, dass niemand angemeldet ist.
    func load() throws -> HomeWidgetSnapshot {
        let data: Data
        do {
            data = try Data(contentsOf: directory.appendingPathComponent("snapshot.json"))
        } catch CocoaError.fileReadNoSuchFile {
            return .loggedOut
        }
        guard let snapshot = try? JSONDecoder().decode(HomeWidgetSnapshot.self, from: data)
        else { return .loggedOut }
        // Der Nachtrag kann älter sein als eine strengere Einstellung zum
        // Datenschutz, deshalb gilt hier noch einmal die des Snapshots.
        return snapshot.merging(pushes().map { $0.allowed(by: snapshot) }).applying(reads())
    }

    /// Nachträge der Notification Service Extension, eine Datei je Nachricht.
    func pushes() -> [HomeWidgetPush] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent("pushes"), includingPropertiesForKeys: nil
        )) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { file in
                guard let data = try? Data(contentsOf: file) else { return nil }
                return try? JSONDecoder().decode(HomeWidgetPush.self, from: data)
            }
    }
}

// MARK: - Snapshot

struct HomeWidgetSnapshot {

    enum State: String, Decodable { case ready, loggedOut }
    enum Privacy: String, Decodable { case full, names, counts }

    var state = State.loggedOut
    /// Lässt sich der Stand nicht lesen, gilt der strengste.
    var privacy = Privacy.counts
    /// Millisekunden, wie alle Zeiten hier.
    var generatedAt = 0
    var locale: String?
    var colors = HomeWidgetColors()
    var strings = HomeWidgetStrings()
    var unread = Unread()
    var filters: [Filter] = []
    var chats: [Row] = []
    var people: [Row] = []
    var spaces: [Space] = []
    var birthdays: [Birthday] = []
    var networks: [Network] = []
    var reminder: Reminder?
    var gaming: Gaming?
    /// Alle Runden, neueste zuerst.
    var tables: [Table] = []
    /// Nur für die Live Activity.
    var table: Table?
    var home: Home?
    /// Steht nicht im Snapshot, siehe HomeWidgetReads.swift.
    var reads: [String: HomeWidgetRead] = [:]

    static let loggedOut = HomeWidgetSnapshot()

    struct Unread {
        var chats = 0
        var mentions = 0
        /// Räume hinter `chats` als `<konto>|<raum-id>`.
        var rooms: Set<String> = []
        /// Die ungelesenen davon.
        var known: [String: Room] = [:]
    }

    struct Filter: Identifiable {
        let id: String
        let title: String
    }

    /// Ersatz für ein fehlendes Bild.
    struct Tint: Equatable {
        let background: HomeWidgetColor
        let foreground: HomeWidgetColor
    }

    /// Bild einer Zeile, Kachel, Person oder eines Geburtstags.
    struct Avatar {
        /// Dateiname unter `avatars/`.
        let file: String?
        let initials: String
        let tint: Tint?
    }

    /// Ein Chat oder eine Person.
    struct Row: Identifiable {
        let id: String
        let client: String
        let roomIds: [String]
        let title: String
        var preview: String?
        let noPreviewRooms: [String]
        var time: Int
        var unread: Int
        var mention: Bool
        let muted: Bool
        let favourite: Bool
        let network: String?
        let filters: [String]
        let avatar: Avatar
        let url: URL
    }

    struct Space: Identifiable {
        let id: String
        let client: String
        let title: String
        var unread: Int
        let avatar: Avatar
        let url: URL
    }

    struct Birthday {
        let title: String
        let month: Int
        let day: Int
        let year: Int?
        let avatar: Avatar
        let url: URL
    }

    struct Network {
        enum State: String, Decodable { case connected, disconnected, unknown }

        let id: String
        let title: String
        /// Dateiname unter `logos/`.
        let logo: String?
        let client: String
        var state: State
        var checkedAt: Int?
        /// Für die Provisioning-API; `nil`: nie selbst nachfragen.
        let slug: String?
    }

    struct Reminder {
        let title: String
        let time: Int
    }

    struct Gaming {
        var updatedAt: Int
        var friends: [Friend]
        var voice: [Voice]

        struct Friend {
            let title: String
            /// `nil`: spielt gerade nicht.
            var game: String?
            let client: String
            let roomId: String
            let avatar: Avatar
            let url: URL
        }

        struct Voice {
            let title: String
            var people: [String]
            let client: String
            let roomId: String
            let url: URL
            let joinUrl: URL?
        }
    }

    struct Table: Identifiable {
        enum Kind: String, Decodable {
            /// Eigener Raum der D&D-Bridge, mit Werten.
            case stage
            /// Runde in der Gruppe eines anderen Netzes: nur, was dort steht.
            case chat
        }

        var kind = Kind.stage
        let title: String
        let client: String
        let roomId: String
        let url: URL
        /// Letzte Nachricht im Raum, nicht die letzte Abfrage.
        var updatedAt: Int
        var paused: Bool
        /// Text dazu: `HomeWidgetStrings.doing`.
        var doing: String?
        var spotlight: Spotlight?
        /// Helden vor Gegnern.
        var heroes: [Hero]
        var unread = 0
        /// Titel des letzten Szenenbilds.
        var scene: String?
        /// Das Letzte, was die Spielleitung schrieb.
        var line: String?
        /// Die Spielleitung wartet auf eine Wahl.
        var offer: Offer?

        var id: String { "\(client)|\(roomId)" }

        struct Offer {
            /// Leer, wenn der Text nicht gezeigt werden darf.
            let options: [String]
        }

        struct Spotlight {
            let who: String
            let ask: String?
        }

        struct Hero {
            let name: String
            let foe: Bool
            let values: [Value]
            let conditions: [String]
        }

        struct Value {
            let label: String
            let value: String
            let low: Bool
        }
    }

    struct Home {
        let url: URL
        let notice: Notice?
        var status: Status?
        /// Wann das Widget zuletzt selbst nachgesehen hat, nie im Snapshot.
        var checkedAt: Int?

        struct Notice {
            let text: String?
            let time: Int
            let url: URL?
        }

        struct Status {
            /// Letzte Änderung im Haus, nicht die letzte Abfrage: Ein ruhiges
            /// Haus darf Stunden alt sein.
            let updatedAt: Int
            let pvWatts: Double?
            let batteryPercent: Double?
            let lightsOn: [String]
            let coversOpen: [String]
            let climate: [Climate]
            let exposed: [String]
        }

        struct Climate {
            let name: String
            let current: Double?
            let target: Double?
        }
    }
}

// MARK: - Farben und Texte

/// `#RRGGBB`, Anteile von 0 bis 1.
struct HomeWidgetColor: Equatable, Decodable {
    let red: Double
    let green: Double
    let blue: Double

    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16)
        else { return nil }
        red = Double(value >> 16 & 0xFF) / 255
        green = Double(value >> 8 & 0xFF) / 255
        blue = Double(value & 0xFF) / 255
    }

    init(from decoder: Decoder) throws {
        let hex = try decoder.singleValueContainer().decode(String.self)
        guard let color = HomeWidgetColor(hex: hex) else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: hex)
            )
        }
        self = color
    }
}

/// Für die Live Activity, als `#RRGGBB` wie im Snapshot.
extension HomeWidgetColor: Encodable, Hashable {
    func encode(to encoder: Encoder) throws {
        let parts = [red, green, blue].map { String(format: "%02X", Int(($0 * 255).rounded())) }
        var container = encoder.singleValueContainer()
        try container.encode("#" + parts.joined())
    }
}

struct HomeWidgetColors: Equatable {

    enum Role: String, CaseIterable {
        case background, surface, onSurface, onSurfaceVariant
        case primary, onPrimary, primaryContainer, onPrimaryContainer
        case error, onError, success, warning, outlineVariant
    }

    var light: [String: HomeWidgetColor] = [:]
    var dark: [String: HomeWidgetColor] = [:]

    /// `nil`, solange die App noch nichts geschrieben hat.
    func color(_ role: Role, dark isDark: Bool) -> HomeWidgetColor? {
        (isDark ? dark : light)[role.rawValue]
    }
}

struct HomeWidgetStrings {

    enum Key: String, CaseIterable {
        case chats, people, spaces, unread, birthdays, gaming, networks, table, dice, home
        case newChat, noChats, noSpaces, gone, allRead, hidden, loggedOut, updated, noPreview
        case noBirthdays, turnsAge, nobodyPlaying, voice
        case connected, disconnected, unknown, allConnected
        case tables, offer, noTable, tablePaused, turn, roll
        case homePv, homeBattery, homeLights, homeCovers, homeClimate, homeExposed, homeNothing
    }

    var values: [String: String] = [:]

    subscript(key: Key) -> String { values[key.rawValue] ?? "" }

    /// Was die Spielleitung gerade tut (`table.doing`).
    func doing(_ value: String) -> String? { values["doing.\(value)"] }
}

// MARK: - Antippen

/// Adressen, die das Widget selbst baut, wie `HomeWidgetLink` in Dart
/// (lib/home_widgets/home_widget_link.dart). Alles andere steht fertig im
/// Snapshot.
enum HomeWidgetLink {

    /// Die Chatliste, für alles neben den Zeilen.
    static let chats = url("chats", [])
    /// Einstellungen → Netze.
    static let networks = url("networks", [])
    /// „Neuer Chat“
    static let newChat = url("new", [])
    /// Die Claude-App; öffnet nur die App selbst (`HomeWidgetOpener`), der
    /// Router kennt sie nicht.
    static let claude = URL(string: "claude://")!

    static func room(_ id: String, client: String) -> URL {
        url("room", [("id", id), ("client", client)])
    }

    /// Nicht `URLComponents`: Es ließe `!`, `:` und `+` stehen, Dart kodiert
    /// sie.
    static func encode(_ value: String) -> String {
        var unreserved = CharacterSet(charactersIn: "-._~")
        unreserved.insert(charactersIn: "a"..."z")
        unreserved.insert(charactersIn: "A"..."Z")
        unreserved.insert(charactersIn: "0"..."9")
        return value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static func url(_ target: String, _ query: [(String, String)]) -> URL {
        let parameters = query.map { name, value in "\(name)=\(encode(value))" }
        let suffix = parameters.isEmpty ? "" : "?" + parameters.joined(separator: "&")
        return URL(string: "com.deltastone.chat-dev://widget/\(target)\(suffix)")!
    }
}

// MARK: - Nachträge

/// Eine neue Nachricht aus einem Push.
struct HomeWidgetPush {
    let client: String
    let roomId: String
    let time: Int
    var title: String?
    var preview: String?
    /// Geschriebenes, keine Stimme und kein Bild.
    var isText = false
    /// Ein Angebot der Spielleitung (`ForeignTable.offerEnd` in Dart).
    var isOffer = false

    fileprivate var roomKey: String { "\(client)|\(roomId)" }

    fileprivate func belongs(to row: HomeWidgetSnapshot.Row) -> Bool {
        row.client == client && row.roomIds.contains(roomId)
    }

    /// Was der Datenschutz-Stand des Snapshots von diesem Nachtrag übrig lässt.
    /// Kennt der Snapshot den Raum nicht, keine Vorschau.
    func allowed(by snapshot: HomeWidgetSnapshot) -> HomeWidgetPush {
        var push = self
        if snapshot.privacy == .counts { push.title = nil }
        let row = snapshot.chats.first(where: belongs)
        if snapshot.privacy != .full || row?.noPreviewRooms.contains(roomId) ?? true {
            push.preview = nil
        }
        return push
    }
}

extension HomeWidgetSnapshot {

    /// Der Snapshot mit den Nachträgen, nach den sieben Regeln unter
    /// „Nachträge“ in docs/HOME_WIDGETS.md.
    func merging(_ pushes: [HomeWidgetPush]) -> HomeWidgetSnapshot {
        guard state == .ready else { return self }
        var result = self
        var changed = false

        for (index, row) in chats.enumerated() {
            guard let next = row.merging(pushes) else { continue }
            result.chats[index] = next
            changed = true
            result.remember(pushes, in: row)
            if row.unread == 0 { result.countNewlyUnread(row) }
            result.unread.rooms.formUnion(row.roomIds.map { "\(row.client)|\($0)" })
        }

        // Wer nur unter den Personen steht (lange nichts geschrieben), rückt mit
        // einer neuen Nachricht in die Chatliste.
        let listed = Set(chats.map(\.id))
        for person in people where !listed.contains(person.id) {
            guard let next = person.merging(pushes) else { continue }
            result.chats.append(next)
            changed = true
            result.remember(pushes, in: person)
            if person.unread == 0 { result.countNewlyUnread(person) }
            result.unread.rooms.formUnion(person.roomIds.map { "\(person.client)|\($0)" })
        }

        let known = chats + people
        let strangers = pushes.filter { push in
            push.time > generatedAt && !known.contains(where: push.belongs)
        }
        for (roomKey, news) in Dictionary(grouping: strangers, by: \.roomKey)
            .sorted(by: { $0.key < $1.key })
        {
            guard let newest = news.newest else { continue }
            changed = true
            result.unread.known[roomKey, default: .init()].pushes += news.map(\.time)
            if result.unread.rooms.insert(roomKey).inserted { result.unread.chats += 1 }
            if let row = Row(newest, count: news.count) { result.chats.append(row) }
        }

        for (index, table) in tables.enumerated() {
            guard let next = table.merging(pushes) else { continue }
            result.tables[index] = next
            changed = true
        }
        if let next = table?.merging(pushes) {
            result.table = next
            changed = true
        }

        guard changed else { return self }
        result.people = people.map { $0.merging(pushes) ?? $0 }
        result.chats = result.chats.newestFirst(by: \.time)
        result.tables = result.tables.newestFirst(by: \.updatedAt)
        return result
    }

    /// Merkt sich die Zeiten der Nachträge, die für `row` zählen.
    private mutating func remember(_ pushes: [HomeWidgetPush], in row: Row) {
        for push in pushes where push.belongs(to: row) && push.time > row.time {
            unread.known[push.roomKey, default: .init()].pushes.append(push.time)
        }
    }

    /// Die Zeile war gelesen: Sie zählt jetzt mit, auch in ihren Spaces.
    private mutating func countNewlyUnread(_ row: Row) {
        if !row.muted { unread.chats += 1 }
        for index in spaces.indices where row.filters.contains("space:\(spaces[index].id)") {
            spaces[index].unread += 1
        }
    }
}

extension Array {
    /// `sort` ist nicht zugesichert stabil: bei gleicher Zeit zählt die alte
    /// Reihenfolge.
    func newestFirst(by time: KeyPath<Element, Int>) -> [Element] {
        enumerated()
            .sorted {
                ($1.element[keyPath: time], $0.offset) < ($0.element[keyPath: time], $1.offset)
            }
            .map(\.element)
    }
}

extension [HomeWidgetPush] {
    /// Bei gleicher Zeit der erste, wie in Dart.
    fileprivate var newest: HomeWidgetPush? {
        reduce(nil) { best, push in
            if let best, best.time >= push.time { best } else { push }
        }
    }
}

extension HomeWidgetSnapshot.Row {

    /// `nil`, wenn kein Nachtrag zählt. Maßstab ist die Zeit im Snapshot, nicht
    /// die eines anderen Nachtrags.
    fileprivate func merging(_ pushes: [HomeWidgetPush]) -> Self? {
        let news = pushes.filter { $0.belongs(to: self) && $0.time > time }
        guard let newest = news.newest else { return nil }
        var row = self
        row.time = newest.time
        row.preview = newest.preview
        row.unread += news.count
        return row
    }

    /// Zeile für einen Raum, den der Snapshot nicht kennt; `nil` ohne Namen.
    fileprivate init?(_ push: HomeWidgetPush, count: Int) {
        guard let title = push.title else { return nil }
        self.init(
            id: push.roomKey, client: push.client, roomIds: [push.roomId], title: title,
            preview: push.preview, noPreviewRooms: [], time: push.time, unread: count,
            mention: false, muted: false, favourite: false, network: nil, filters: [],
            avatar: .init(file: nil, initials: Self.initials(title), tint: nil),
            url: HomeWidgetLink.room(push.roomId, client: push.client)
        )
    }

    /// Wie `avatarFallbackLetters` in lib/widgets/avatar.dart.
    private static func initials(_ name: String) -> String {
        let words = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
        guard let first = words.first?.first, let last = words.last?.first else { return "@" }
        return words.count == 1 ? String(first) : "\(first)\(last)"
    }
}

extension HomeWidgetSnapshot.Table {

    /// So beginnt eine Nachricht der Spielleitung, wie in
    /// lib/presentation/foreign_table.dart.
    private static let speaker = "SL: "

    /// `nil`, wenn kein Nachtrag zählt.
    fileprivate func merging(_ pushes: [HomeWidgetPush]) -> Self? {
        let news = pushes.filter {
            $0.client == client && $0.roomId == roomId && $0.time > updatedAt
        }
        guard let newest = news.newest else { return nil }
        var table = self
        table.updatedAt = newest.time
        table.unread += news.count
        // Stimme und Bild gehören zu dem, was die Spielleitung davor schrieb.
        let texts = news.filter(\.isText)
        if let last = texts.newest {
            // Jeder Text beantwortet das Angebot oder löst es ab.
            table.offer = last.isOffer ? .init(options: []) : nil
        }
        let said = texts.filter { $0.preview?.hasPrefix(Self.speaker) ?? false }.newest
        if let said, let preview = said.preview {
            let text = String(preview.dropFirst(Self.speaker.count))
            let line = (said.isOffer ? text.components(separatedBy: " 1. ")[0] : text)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // „Eli:“ sagt nur, wer wählt.
            if !said.isOffer || !line.hasSuffix(":") || line.count > 40 { table.line = line }
        }
        return table
    }
}

// MARK: - Lesen

/// Ein Element, das kaputt sein darf, ohne die Liste mitzureißen.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) {
        value = try? Value(from: decoder)
    }
}

/// Felder nach Namen lesen. Was fehlt oder den falschen Typ hat, ist `nil`
/// bzw. leer; nur `require` lässt das Element ausfallen.
struct HomeWidgetFields {

    private struct Name: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private let container: KeyedDecodingContainer<Name>

    init(_ decoder: Decoder) throws {
        container = try decoder.container(keyedBy: Name.self)
    }

    func require<T: Decodable>(_ name: String) throws -> T {
        try container.decode(T.self, forKey: Name(stringValue: name))
    }

    func value<T: Decodable>(_ name: String) -> T? {
        try? container.decode(T.self, forKey: Name(stringValue: name))
    }

    func list<T: Decodable>(_ name: String) -> [T] {
        let items: [Lenient<T>?]? = value(name)
        return items?.compactMap { $0?.value } ?? []
    }

    func dictionary<T: Decodable>(_ name: String) -> [String: T] {
        let items: [String: Lenient<T>?]? = value(name)
        return items?.compactMapValues { $0?.value } ?? [:]
    }

    /// Die Felder des Bildes stehen bei jeder Zeile und Kachel gleich.
    func avatar() -> HomeWidgetSnapshot.Avatar {
        .init(file: value("avatar"), initials: value("initials") ?? "", tint: value("tint"))
    }
}

extension HomeWidgetPush: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        client = try fields.require("client")
        roomId = try fields.require("roomId")
        time = try fields.require("time")
        title = fields.value("title")
        preview = fields.value("preview")
        isText = fields.value("text") ?? false
        isOffer = fields.value("offer") ?? false
    }
}

extension HomeWidgetSnapshot: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        // Eine neuere Fassung kann alles anders meinen, auch Farben und Texte.
        guard fields.value("version") ?? 0 <= 1 else { return }
        state = fields.value("state") ?? .loggedOut
        locale = fields.value("locale")
        colors = fields.value("colors") ?? .init()
        strings.values = fields.dictionary("strings")
        guard state == .ready else { return }
        privacy = fields.value("privacy") ?? .counts
        generatedAt = fields.value("generatedAt") ?? 0
        unread = fields.value("unread") ?? .init()
        filters = fields.list("filters")
        chats = fields.list("chats")
        people = fields.list("people")
        spaces = fields.list("spaces")
        birthdays = fields.list("birthdays")
        networks = fields.list("networks")
        reminder = fields.value("reminder")
        gaming = fields.value("gaming")
        table = fields.value("table")
        // Bis die App nach einem Update zum ersten Mal läuft, gibt es nur diesen.
        tables = fields.list("tables")
        if tables.isEmpty, let table { tables = [table] }
        home = fields.value("home")
    }
}

extension HomeWidgetColors: Encodable, Hashable {}

extension HomeWidgetColors: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        light = fields.dictionary("light")
        dark = fields.dictionary("dark")
    }
}

extension HomeWidgetSnapshot.Unread: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        chats = fields.value("chats") ?? 0
        mentions = fields.value("mentions") ?? 0
        rooms = Set(fields.list("rooms"))
        // Schreibt eine ältere App die Zeiten noch nicht, ist nichts belegt.
        if let times: [String: Int?] = fields.value("times") {
            known = times.mapValues { Room(latest: $0) }
        } else {
            known = Dictionary(uniqueKeysWithValues: rooms.map { ($0, Room()) })
        }
    }
}

extension HomeWidgetSnapshot.Filter: Decodable {}
extension HomeWidgetSnapshot.Tint: Decodable {}
extension HomeWidgetSnapshot.Reminder: Decodable {}
extension HomeWidgetSnapshot.Home.Climate: Decodable {}
extension HomeWidgetSnapshot.Table.Spotlight: Decodable {}

extension HomeWidgetSnapshot.Row: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        id = try fields.require("id")
        client = try fields.require("client")
        title = try fields.require("title")
        url = try fields.require("url")
        roomIds = fields.list("roomIds")
        preview = fields.value("preview")
        noPreviewRooms = fields.list("noPreviewRooms")
        time = fields.value("time") ?? 0
        unread = fields.value("unread") ?? 0
        mention = fields.value("mention") ?? false
        muted = fields.value("muted") ?? false
        favourite = fields.value("favourite") ?? false
        network = fields.value("network")
        filters = fields.list("filters")
        avatar = fields.avatar()
    }
}

extension HomeWidgetSnapshot.Space: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        id = try fields.require("id")
        client = try fields.require("client")
        title = try fields.require("title")
        url = try fields.require("url")
        unread = fields.value("unread") ?? 0
        avatar = fields.avatar()
    }
}

extension HomeWidgetSnapshot.Birthday: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        title = try fields.require("title")
        month = try fields.require("month")
        day = try fields.require("day")
        url = try fields.require("url")
        year = fields.value("year")
        avatar = fields.avatar()
    }
}

extension HomeWidgetSnapshot.Network: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        id = try fields.require("id")
        title = try fields.require("title")
        client = try fields.require("client")
        logo = fields.value("logo")
        state = fields.value("state") ?? .unknown
        checkedAt = fields.value("checkedAt")
        slug = fields.value("slug")
    }
}

extension HomeWidgetSnapshot.Gaming: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        updatedAt = fields.value("updatedAt") ?? 0
        friends = fields.list("friends")
        voice = fields.list("voice")
    }
}

extension HomeWidgetSnapshot.Gaming.Friend: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        title = try fields.require("title")
        client = try fields.require("client")
        roomId = try fields.require("roomId")
        url = try fields.require("url")
        game = fields.value("game")
        avatar = fields.avatar()
    }
}

extension HomeWidgetSnapshot.Gaming.Voice: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        title = try fields.require("title")
        client = try fields.require("client")
        roomId = try fields.require("roomId")
        url = try fields.require("url")
        people = fields.list("people")
        joinUrl = fields.value("joinUrl")
    }
}

extension HomeWidgetSnapshot.Table: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        title = try fields.require("title")
        client = try fields.require("client")
        roomId = try fields.require("roomId")
        url = try fields.require("url")
        updatedAt = fields.value("updatedAt") ?? 0
        paused = fields.value("paused") ?? false
        doing = fields.value("doing")
        spotlight = fields.value("spotlight")
        heroes = fields.list("heroes")
        kind = fields.value("kind") ?? .stage
        unread = fields.value("unread") ?? 0
        scene = fields.value("scene")
        line = fields.value("line")
        offer = fields.value("offer")
    }
}

extension HomeWidgetSnapshot.Table.Offer: Decodable {
    init(from decoder: Decoder) throws {
        options = try HomeWidgetFields(decoder).list("options")
    }
}

extension HomeWidgetSnapshot.Table.Hero: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        name = try fields.require("name")
        foe = fields.value("foe") ?? false
        values = fields.list("values")
        conditions = fields.list("conditions")
    }
}

extension HomeWidgetSnapshot.Table.Value: Encodable, Hashable {}

extension HomeWidgetSnapshot.Table.Value: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        label = try fields.require("label")
        value = try fields.require("value")
        low = fields.value("low") ?? false
    }
}

extension HomeWidgetSnapshot.Home: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        url = try fields.require("url")
        notice = fields.value("notice")
        status = fields.value("status")
    }
}

extension HomeWidgetSnapshot.Home.Notice: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        text = fields.value("text")
        time = fields.value("time") ?? 0
        url = fields.value("url")
    }
}

extension HomeWidgetSnapshot.Home.Status: Decodable {
    init(from decoder: Decoder) throws {
        let fields = try HomeWidgetFields(decoder)
        updatedAt = fields.value("updatedAt") ?? 0
        pvWatts = fields.value("pvWatts")
        batteryPercent = fields.value("batteryPercent")
        lightsOn = fields.list("lightsOn")
        coversOpen = fields.list("coversOpen")
        climate = fields.list("climate")
        exposed = fields.list("exposed")
    }
}
