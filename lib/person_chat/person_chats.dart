import 'dart:async';
import 'dart:convert';

import 'package:async/async.dart' show StreamGroup;
import 'package:collection/collection.dart';
import 'package:fluffychat/contacts/contact_book.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/contact_merges.dart';
import 'package:fluffychat/contacts/contact_names.dart';
import 'package:fluffychat/contacts/steam_friends.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/person_chat/deleted_chats.dart';
import 'package:fluffychat/stickers/default_sticker_packs.dart';
import 'package:fluffychat/utils/stale_last_events.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Schlüssel einer Person für die Route `/rooms/person/<key>`: die
/// alphabetisch kleinste Matrix-ID ihrer Chats, base64url ohne `=`.
///
/// Zusammenführungen haben keine eigene Kennung (sie sind nur Mengen von
/// Schlüsseln in den Account-Daten), die kleinste ID bleibt aber gleich,
/// solange kein Chat mit noch kleinerer ID dazukommt.
String personChatKey(Iterable<String> userIds) {
  final smallest = userIds.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
  return base64Url.encode(utf8.encode(smallest)).replaceAll('=', '');
}

/// Die Matrix-ID, aus der [personChatKey] den Schlüssel gemacht hat, sonst
/// null.
String? userIdOfPersonChatKey(String key) {
  try {
    final id = utf8.decode(base64Url.decode(base64Url.normalize(key)));
    return id.startsWith('@') ? id : null;
  } on FormatException {
    return null;
  }
}

/// Schlüssel für einen Raum ohne Person (Gruppe, Bot-Chat, …): die Raum-ID
/// `!…`, base64url ohne `=`. Lässt sich von [personChatKey] unterscheiden,
/// weil die ID mit `!` statt `@` beginnt.
String roomChatKey(String roomId) =>
    base64Url.encode(utf8.encode(roomId)).replaceAll('=', '');

/// Die Raum-ID, aus der [roomChatKey] den Schlüssel gemacht hat, sonst null.
String? roomIdOfPersonChatKey(String key) {
  try {
    final id = utf8.decode(base64Url.decode(base64Url.normalize(key)));
    return id.startsWith('!') ? id : null;
  } on FormatException {
    return null;
  }
}

/// Messenger (Neuer Chat): Schlüssel für jemanden ohne Chat (nur im
/// Adressbuch oder ein Kontakt wie ein Steam-Freund): `#` und die Kennung
/// des Adressbuch-Eintrags, sonst die Matrix-ID des ersten Kontakts ohne
/// Chat; base64url ohne `=`. Lässt sich von [personChatKey] (`@`) und
/// [roomChatKey] (`!`) unterscheiden. Die Kennung des Eintrags ist je Gerät
/// eine andere; der Schlüssel taugt also nur für die Route, nicht für die
/// Account-Daten.
String newChatKey(ContactPerson person) {
  final id =
      person.entry?.id ?? person.pending.firstOrNull?.userId ?? person.name;
  return base64Url.encode(utf8.encode('#$id')).replaceAll('=', '');
}

/// Route des Chats, in dem [roomId] liegt: der Personen-Chat, zu dem der Raum
/// gehört, sonst der Raum allein. `room` wählt ihn als Kanal vor.
String personChatRouteOfRoom(
  Client client,
  String roomId, {
  Map<String, String> queryParameters = const {},
}) {
  final key =
      PersonChats.of(client).index.value.byRoomId[roomId]?.key ??
      roomChatKey(roomId);
  return Uri(
    path: '/rooms/person/$key',
    queryParameters: {...queryParameters, 'room': roomId},
  ).toString();
}

/// Der gerade offene Personen-Chat, damit Benachrichtigungen für seine Räume
/// im Vordergrund schweigen (MatrixState.activeRoomIds). Gesetzt und geleert
/// von PersonChatPage; [owner] verhindert, dass eine schließende Seite die
/// eben geöffnete überschreibt.
abstract class OpenPersonChat {
  static Object? _owner;

  /// Alle Räume des offenen Personen-Chats.
  static final ValueNotifier<Set<String>> roomIds = ValueNotifier(const {});

  /// Der gewählte Kanal (Raum, in den die Antwort geht).
  static String? selectedRoomId;

  static void set(Object owner, Set<String> rooms, String? selected) {
    _owner = owner;
    selectedRoomId = selected;
    if (!const SetEquality<String>().equals(roomIds.value, rooms)) {
      roomIds.value = rooms;
    }
  }

  static void clear(Object owner) {
    if (_owner != owner) return;
    _owner = null;
    selectedRoomId = null;
    roomIds.value = const {};
  }
}

/// Was beim Teilen/Weiterleiten in einen Raum mitkam (`extra` der Route
/// `/rooms/<id>`). go_router verliert `extra` beim Umleiten auf den
/// Personen-Chat, daher hier bis PersonChatPage es abholt. Schlüssel ist die
/// Raum-ID, bei jemandem ohne Chat `person/<newChatKey>`
/// ([personChatActiveId]; `extra` trägt dort die Person).
abstract class PendingShare {
  static final _items = <String, List<Object>>{};

  static void put(String key, List<Object> items) => _items[key] = items;

  static bool has(String key) => _items.containsKey(key);

  static List<Object>? take(String key) => _items.remove(key);
}

/// Wert für `activeChat` der Chatliste, solange ein Personen-Chat offen ist;
/// kann mit keiner Raum-ID kollidieren.
String? personChatActiveId(String? personKey) =>
    personKey == null ? null : 'person/$personKey';

/// Fasst die Räume einer sortierten Chatliste je Person zusammen.
///
/// Der erste Raum einer Person in der Liste wird zu ihrem Eintrag, ihre
/// übrigen Räume fallen weg. Weil der Client angeheftete Räume nach oben und
/// sonst nach neuester Aktivität sortiert, steht die Person damit dort, wo ihr
/// „bester“ Raum stünde. Räume ohne Person bleiben unverändert.
List<Object> collapseByPerson<R extends Object, P extends Object>(
  Iterable<R> rooms,
  P? Function(R room) personOf,
) {
  final seen = <P>{};
  final result = <Object>[];
  for (final room in rooms) {
    final person = personOf(room);
    if (person == null) {
      result.add(room);
    } else if (seen.add(person)) {
      result.add(person);
    }
  }
  return result;
}

/// Index des Ereignisses aus [lastEvents] (eines je Raum), das Vorschau
/// einer Person wird: das neueste lesbare. Versteckte („Chat geöffnet“,
/// Reaktionen) und nicht entschlüsselte zählen nicht; null, wenn keines
/// lesbar ist.
int? newestReadableIndex(List<Event?> lastEvents) {
  int? best;
  for (var i = 0; i < lastEvents.length; i++) {
    final last = lastEvents[i];
    if (last == null ||
        StaleLastEvents.isHiddenPreview(last) ||
        StaleLastEvents.isUndecryptable(last) ||
        last.isCleared) {
      continue;
    }
    if (best == null ||
        last.originServerTs.isAfter(lastEvents[best]!.originServerTs)) {
      best = i;
    }
  }
  return best;
}

/// Messenger: Nur Nachrichten der Person zählen für die Kanalwahl, keine
/// Änderungen der Bridge am Raum.
bool isChannelMessage(Event e) =>
    e.type == EventTypes.Message ||
    e.type == EventTypes.Encrypted ||
    e.type == EventTypes.Sticker;

/// Messenger: Ob [e] den Kanal eines Personen-Chats wählt: eine Nachricht
/// von der Person, nicht von einem selbst ([me]) und nicht vom Bot der
/// Bridge (Fehler und Hinweise etwa des Mail-Bots sind keine Nachricht der
/// Person und zogen den Chat sonst ins falsche Netz). Auch keine Mail von
/// einer Sammeladresse (GitHub- und Forge-Benachrichtigungen im Namen der
/// Person): Auf sie kann man nicht antworten.
bool choosesChannel(Event e, String? me) =>
    e.senderId != me &&
    !isBridgeBot(e.senderId) &&
    !isCollectiveMailGhost(e.senderId) &&
    isChannelMessage(e);

/// Standard-Kanal eines Personen-Chats ohne geladenen Verlauf: der Raum, dessen
/// letzte Nachricht die neueste eingehende ist ([choosesChannel]), sonst der
/// mit der neuesten eigenen Nachricht, sonst der mit der neuesten Aktivität.
/// Gleiche Wahl im Personen-Chat (PersonChatPage, bevor der Verlauf da ist)
/// und für Nachrichten von Siri (lib/utils/siri_persons.dart).
Room defaultChannelRoom(Iterable<Room> rooms, String? me) {
  Room? newestWhere(bool Function(Event e) test) => rooms
      .where((r) => r.lastEvent != null && test(r.lastEvent!))
      .sorted(
        (a, b) =>
            b.lastEvent!.originServerTs.compareTo(a.lastEvent!.originServerTs),
      )
      .firstOrNull;
  return newestWhere((e) => choosesChannel(e, me)) ??
      newestWhere((e) => e.senderId == me && isChannelMessage(e)) ??
      rooms.reduce(
        (a, b) => b.latestEventReceivedTime.isAfter(a.latestEventReceivedTime)
            ? b
            : a,
      );
}

/// [networks] ohne [badge], das schon am Bild steht.
List<ChatNetwork> withoutBadgeNetwork(
  List<ChatNetwork> networks,
  ChatNetwork? badge,
) => badge == null ? networks : networks.where((n) => n != badge).toList();

/// Stellt Chats ohne Nachricht ([isEmpty]) ans Ende der Liste, sonst bleibt
/// die Reihenfolge. Sie fallen nicht weg, die Suche findet sie weiter.
List<T> emptyChatsLast<T>(List<T> entries, bool Function(T entry) isEmpty) {
  final withMessages = <T>[];
  final empty = <T>[];
  for (final entry in entries) {
    (isEmpty(entry) ? empty : withMessages).add(entry);
  }
  return [...withMessages, ...empty];
}

/// Ob ein Eintrag der Chatliste ([Room] oder [PersonChat]) ans Ende gehört:
/// er zeigt „Noch keine Nachrichten“ (meist ein von einer Bridge-Einladung
/// angelegter Raum). Angeheftete, Einladungen und Spaces bleiben, wo sie
/// sind; sie zeigen anderes oder stehen bewusst oben.
bool isEmptyChatListEntry(Object entry) {
  if (entry is PersonChat) {
    return !entry.isFavourite && entry.hasNoMessages;
  }
  if (entry is Room) {
    return !entry.isFavourite &&
        !entry.isSpace &&
        entry.membership == Membership.join &&
        StaleLastEvents.showsNoMessage(entry.lastEvent);
  }
  return false;
}

/// Ein Eintrag der Chatliste und Inhalt der Seite PersonChatPage: eine
/// Person mit ihren Einzelchats (ein oder mehrere Räume, ein Verlauf) oder
/// ein Raum ohne Person (Gruppe, Bot-Chat), siehe [PersonChat.ofRoom].
class PersonChat {
  final String key;

  /// Null bei einem Raum ohne Person ([isRoomOnly]).
  final ContactPerson? person;

  /// Nur die Chats in beigetretenen Einzelräumen, je Raum einer. Bei einem
  /// Raum ohne Person genau einer, mit der Raum-ID als [ContactChat.userId].
  final List<ContactChat> chats;

  PersonChat(this.key, ContactPerson this.person, this.chats);

  /// Ein Raum ohne Person: Gruppe, Bot-Chat oder ein Raum, den der Index
  /// (noch) nicht kennt. Schlüssel aus der Raum-ID ([roomChatKey]).
  PersonChat.ofRoom(Room room)
    : key = roomChatKey(room.id),
      person = null,
      chats = [
        ContactChat(
          network: roomNetwork(room) ?? ChatNetwork.matrix,
          room: room,
          userId: room.id,
          name: room.getDisplayNameWithoutBots(),
          avatarUrl: room.avatar,
        ),
      ];

  bool get isRoomOnly => person == null;

  String get name =>
      person?.name ?? chats.first.room.getDisplayNameWithoutBots();

  String get route => '/rooms/person/$key';

  Iterable<Room> get rooms => chats.map((c) => c.room);

  List<ChatNetwork> get networks => ChatNetwork.values
      .where((n) => chats.any((c) => c.network == n))
      .toList();

  /// Netze, in denen die Person bekannt ist, es aber noch keinen Chat gibt
  /// (ein zugeordneter Steam-Freund); die Logos sind blass.
  List<ChatNetwork> get pendingNetworks => ChatNetwork.values
      .where(
        (n) =>
            !chats.any((c) => c.network == n) &&
            (person?.pending.any((c) => c.network == n) ?? false),
      )
      .toList();

  ContactChat? chatOf(String roomId) =>
      chats.firstWhereOrNull((c) => c.room.id == roomId);

  /// Der Chat mit der neuesten Aktivität, für die Vorschau in der Liste.
  ContactChat get newestChat => chats.reduce(
    (a, b) =>
        b.room.latestEventReceivedTime.isAfter(a.room.latestEventReceivedTime)
        ? b
        : a,
  );

  /// Der Chat für die Vorschau in der Liste: der mit der neuesten Nachricht.
  /// [newestChat] zählt auch Zustandsereignisse (ein von der Bridge eben
  /// angelegter, leerer Raum stünde sonst mit „Noch keine Nachrichten“ da).
  ContactChat get previewChat {
    final index = newestReadableIndex([
      for (final c in chats) c.room.lastEvent,
    ]);
    return index == null ? newestChat : chats[index];
  }

  /// Das Netz am Bild in der Liste: das der neuesten Nachricht, null ohne
  /// Nachricht oder bei Matrix (dafür zeigt WithNetworkBadge kein Logo).
  ChatNetwork? get badgeNetwork {
    final preview = previewChat;
    final last = preview.room.lastEvent;
    if (last == null || StaleLastEvents.showsNoMessage(last)) return null;
    return preview.network == ChatNetwork.matrix ? null : preview.network;
  }

  /// Die Netze rechts in der Zeile: alle außer dem am Bild.
  List<ChatNetwork> get otherNetworks =>
      withoutBadgeNetwork(networks, badgeNetwork);

  /// Ob die Zeile „Noch keine Nachrichten“ zeigen würde.
  bool get hasNoMessages =>
      StaleLastEvents.showsNoMessage(previewChat.room.lastEvent);

  int get notificationCount =>
      chats.fold(0, (sum, c) => sum + c.room.notificationCount);

  int get highlightCount =>
      chats.fold(0, (sum, c) => sum + c.room.highlightCount);

  bool get hasNewMessages => chats.any((c) => c.room.hasNewMessages);

  bool get markedUnread => chats.any((c) => c.room.markedUnread);

  bool get isFavourite => chats.any((c) => c.room.isFavourite);

  /// Stumm erst, wenn alle Räume stumm sind; sonst klingelt ja einer.
  bool get isMuted =>
      chats.every((c) => c.room.pushRuleState != PushRuleState.notify);

  /// Für die Suche in der Chatliste: Name der Person oder eines Raums.
  bool matches(String lowerCaseFilter) =>
      name.toLowerCase().contains(lowerCaseFilter) ||
      chats.any((c) => c.name.toLowerCase().contains(lowerCaseFilter));
}

/// Alle zusammengeführten Personen mit Nachschlagen nach Schlüssel und Raum.
class PersonChatIndex {
  final Map<String, PersonChat> byKey;
  final Map<String, PersonChat> byRoomId;

  /// Messenger (Neuer Chat): Personen ohne Chat nach [newChatKey]; ihr
  /// Chatfenster legt den Chat erst mit der ersten Nachricht an.
  final Map<String, ContactPerson> withoutChat;

  /// Ob die Räume schon geladen waren; vorher heißt „nicht gefunden“ nur
  /// „noch nicht da“.
  final bool ready;

  const PersonChatIndex(
    this.byKey,
    this.byRoomId, {
    this.ready = false,
    this.withoutChat = const {},
  });

  static const empty = PersonChatIndex({}, {});

  /// Die Person zu [key], auch wenn ein neuer Chat mit kleinerer Matrix-ID
  /// (etwa ein Mail-Chat `@email_…`) ihren Schlüssel inzwischen verschoben
  /// hat: dann über den Chat, aus dem der alte Schlüssel stammt.
  ///
  /// Ein Raum-Schlüssel ([roomChatKey]) findet die Person, zu der der Raum
  /// inzwischen gehört; kennt der Index den Raum noch nicht (eben angelegt
  /// oder beigetreten, der Neubau kommt höchstens alle zwei Sekunden), baut
  /// [client] ihn als Raum ohne Person.
  PersonChat? find(String key, {Client? client}) {
    final chat = byKey[key];
    if (chat != null) return chat;
    final roomId = roomIdOfPersonChatKey(key);
    if (roomId != null) {
      final indexed = byRoomId[roomId];
      if (indexed != null) return indexed;
      final room = client?.getRoomById(RoomId(roomId));
      // Messenger (Raum): auch Einladungen in Spaces (Annehmen im
      // Personen-Chat, danach geht es zum Space).
      // Messenger (Chat löschen): ein verlassener Raum ist kein Chat mehr;
      // das SDK kennt ihn bis zum nächsten Sync noch.
      if (room == null ||
          isStickerRoom(room) ||
          (room.membership != Membership.join &&
              room.membership != Membership.invite) ||
          (room.isSpace && room.membership != Membership.invite)) {
        return null;
      }
      return PersonChat.ofRoom(room);
    }
    final userId = userIdOfPersonChatKey(key);
    if (userId == null) return null;
    return byKey.values.firstWhereOrNull(
      (c) => c.chats.any((x) => x.userId == userId),
    );
  }

  /// Alle Personen mit mindestens einem Chat, dazu jeder übrige beigetretene
  /// Raum aus [rooms] als Raum ohne Person ([PersonChat.ofRoom]). Nur
  /// beigetretene Räume zählen; Einladungen, verlassene Räume und Spaces
  /// nicht (sie bleiben in der Chatliste eigene Einträge).
  factory PersonChatIndex.of(
    ContactIndex index, {
    Iterable<Room> rooms = const [],
    bool ready = true,
  }) {
    final byKey = <String, PersonChat>{};
    final byRoomId = <String, PersonChat>{};
    final withoutChat = <String, ContactPerson>{};
    for (final person in index.people) {
      final chats = <ContactChat>[];
      for (final chat in person.chats) {
        final room = chat.room;
        if (room.membership != Membership.join || room.isSpace) continue;
        if (chats.any((c) => c.room.id == room.id)) continue;
        chats.add(chat);
      }
      if (chats.isEmpty) {
        withoutChat[newChatKey(person)] = person;
        continue;
      }
      final chat = PersonChat(
        personChatKey(chats.map((c) => c.userId)),
        person,
        chats,
      );
      byKey[chat.key] = chat;
      for (final c in chats) {
        byRoomId[c.room.id] = chat;
      }
    }
    for (final room in rooms) {
      if (room.membership != Membership.join || room.isSpace) continue;
      // Messenger: der Raum der mitgelieferten Sticker steht nirgends.
      if (isStickerRoom(room)) continue;
      if (byRoomId.containsKey(room.id)) continue;
      final chat = PersonChat.ofRoom(room);
      byKey[chat.key] = chat;
      byRoomId[room.id] = chat;
    }
    return PersonChatIndex(
      byKey,
      byRoomId,
      ready: ready,
      withoutChat: withoutChat,
    );
  }

  /// Die Chatliste mit einem Eintrag je Person: [Room] oder [PersonChat].
  List<Object> collapse(Iterable<Room> rooms) =>
      collapseByPerson<Room, PersonChat>(rooms, (r) => byRoomId[r.id]);
}

/// Hält den Index je Client aktuell, für Chatliste und Personen-Chat.
///
/// Baut ihn wie die Seite Kontakte bei Raum-Updates und geänderten
/// Zusammenführungen neu, höchstens alle zwei Sekunden. Das Adressbuch kommt
/// aus dem Cache oder wird nur gelesen, wenn der Zugriff schon erlaubt ist:
/// nach dem Zugriff fragt allein die Seite Kontakte, nie die Chatliste. Ohne
/// Adressbuch führen nur die Gruppen aus den Account-Daten und gleiche
/// Telefonnummern zusammen.
class PersonChats {
  static final _instances = Expando<PersonChats>();

  static PersonChats of(Client client) =>
      _instances[client] ??= PersonChats._(client);

  /// Messenger: der Index, falls die App ihn für [client] schon baut; null in
  /// einer Engine ohne Oberfläche (Siri, Antwort aus der Mitteilung).
  static PersonChats? existing(Client client) => _instances[client];

  final Client client;
  final ValueNotifier<PersonChatIndex> index = ValueNotifier(
    PersonChatIndex.empty,
  );
  final _changes = StreamController<bool>.broadcast();
  bool _ready = false;

  PersonChats._(this.client) {
    client.onSync.stream
        .where(
          (s) =>
              s.hasRoomUpdate ||
              // Messenger (Chat leeren): auch geleert auf einem anderen Gerät.
              changesContacts(s) ||
              (s.accountData?.any(
                    (e) => e.type == deletedChatsAccountDataType,
                  ) ??
                  false),
        )
        .rateLimit(const Duration(seconds: 2))
        .listen((_) => rebuild());
    // Ein neuer Raum (etwa ein eben angelegter Mail-Chat) kommt sofort in den
    // Index: Sonst stünde er bis zum nächsten Neubau als eigener Eintrag in
    // der Chatliste und spränge dann in die Person.
    client.onSync.stream
        .where((s) => _ready && _hasNewRoom(s))
        .listen((_) => rebuild());
    _init();
  }

  Set<String> _knownRoomIds = const {};

  bool _hasNewRoom(SyncUpdate sync) => [
    ...?sync.rooms?.join?.keys,
    ...?sync.rooms?.invite?.keys,
  ].any((id) => !_knownRoomIds.contains(id));

  /// Die Raum-Updates der Chatliste plus jeder neue Index, damit die Liste
  /// auch neu zeichnet, wenn sich nur eine Zusammenführung geändert hat.
  Stream<bool> withChanges(Stream<bool> roomUpdates) =>
      StreamGroup.merge([roomUpdates, _changes.stream]);

  Future<void> _init() async {
    await client.roomsLoading;
    await client.accountDataLoading;
    _ready = true;
    rebuild();
    unawaited(membersLoaded);
    ContactBook.loaded.addListener(rebuild);
    ContactBook.watchChanges();
    SteamFriends.changed.addListener(rebuild);
    unawaited(SteamFriends.refresh(client));
    try {
      // Auch beim ersten Start fragen (notDetermined): Ohne Adressbuch
      // landen Mail-Chats nicht bei der Person, deren Eintrag die Adresse
      // hat. ContactBook.load fragt dann einmal nach dem Zugriff.
      if (ContactBook.cached == null &&
          await ContactBook.status() != ContactBookStatus.denied) {
        await ContactBook.load();
      }
    } catch (e) {
      // Kein Adressbuch auf dieser Plattform: dann eben ohne.
      Logs().v('Personen-Chats ohne Adressbuch', e);
    }
  }

  /// Fertig, wenn Namen und Bilder der Gegenüber aus der Datenbank da sind.
  late final Future<void> membersLoaded = _loadMembers();

  /// Nach einem Start kennt das SDK die Mitglieder eines Raums erst, wenn man
  /// ihn öffnet oder jemand schreibt. Bis dahin stünde „Signal 1234…“ in
  /// „Neuer Chat“ und in den Homescreen-Widgets, und Gruppen fehlte das Netz.
  Future<void> _loadMembers() async {
    await client.roomsLoading;
    await client.accountDataLoading;
    final rooms = client.rooms
        .where((r) => r.lastEvent != null && !r.isSpace)
        .sortedBy((r) => r.lastEvent!.originServerTs)
        .reversed
        .take(300);
    for (final room in rooms) {
      final ids = <String>{
        ?room.directChatMatrixID,
        ...?room.summary.mHeroes,
        ?room.lastEvent?.senderId,
      }..remove(client.userID);
      for (final id in ids) {
        if (room.getState(EventTypes.RoomMember, id) != null) continue;
        // Nur aus der Datenbank: Hunderte Anfragen an den Server beim Start
        // wären zu viel.
        await room.requestUser(
          UserId(id),
          ignoreErrors: true,
          requestState: false,
          requestProfile: false,
        );
      }
    }
    // Immer: Auch die Chatliste lädt Mitglieder nach, ohne dass der Index es
    // merkt.
    rebuild();
  }

  final _previewRequested = <String>{};

  /// Räume ohne Vorschau (nach einer frischen Anmeldung kam im ersten Sync
  /// oft keine Nachricht mit) holen ihre letzte Nachricht einmal vom Server;
  /// das SDK speichert sie und meldet ein Raum-Update.
  void _requestMissingPreviews() {
    for (final room in client.rooms) {
      if (room.membership != Membership.join ||
          room.isSpace ||
          room.lastEvent != null ||
          !_previewRequested.add(room.id)) {
        continue;
      }
      unawaited(
        room.refreshLastEvent().catchError((Object e) {
          Logs().v('Vorschau für ${room.id} nicht geholt', e);
          return null;
        }),
      );
    }
  }

  void rebuild() {
    _knownRoomIds = {for (final room in client.rooms) room.id};
    if (_ready) _requestMissingPreviews();
    index.value = buildPersonChatIndex(client, ready: _ready);
    _changes.add(true);
  }
}

/// Der Index aus den Räumen von [client], Zusammenführungen, Steam-Freunden
/// und dem Adressbuch, soweit es schon geladen ist ([ContactBook.cached]).
PersonChatIndex buildPersonChatIndex(Client client, {bool ready = true}) {
  final book = ContactBook.cached?.entries ?? const <ContactBookEntry>[];
  return PersonChatIndex.of(
    buildContactIndex(
      client,
      book,
      ContactMerges.of(client),
      SteamFriends.pendingContacts(client),
    ),
    rooms: client.rooms,
    ready: ready,
  );
}
