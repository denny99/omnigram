// ignore_for_file: depend_on_referenced_packages, invalid_use_of_internal_member

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/contacts/birthday.dart';
import 'package:fluffychat/home_widgets/home_widget_builder.dart';
import 'package:fluffychat/home_widgets/home_widget_privacy.dart';
import 'package:fluffychat/l10n/l10n_de.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/person_chat/delete_on_read.dart';
import 'package:fluffychat/person_chat/disappearing_timer.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show Response;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Client client;
  const seed = Color(0xFF5625BA);
  final now = DateTime(2026, 12, 25, 21);

  setUp(() async {
    client = Client(
      'home_widget_test',
      httpClient: MockClient((_) async => Response('{}', 404)),
      database: await MatrixSdkDatabase.init(
        'home_widget_test',
        database: await databaseFactoryFfi.openDatabase(
          ':memory:',
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  });

  void state(
    Room room,
    String type,
    Map<String, Object?> content, [
    String key = '',
  ]) => room.setState(
    StrippedStateEvent(
      type: type,
      content: content,
      senderId: UserId('@a:x'),
      stateKey: key,
    ),
  );

  Future<Room> room(
    String id, {
    String? name,
    int at = 0,
    int count = 0,
    Map<String, Object?> content = const {'msgtype': 'm.text', 'body': 'Text'},
    bool loaded = true,
  }) async {
    final room = Room(
      id: RoomId('!$id:x'),
      client: client,
      notificationCount: count,
      membership: Membership.join,
    );
    client.rooms.add(room);
    state(room, EventTypes.RoomName, {'name': name ?? id});
    if (at > 0) {
      room.lastEvent = Event(
        type: EventTypes.Message,
        content: content,
        eventId: EventId('\$$id'),
        senderId: UserId('@a:x'),
        originServerTs: DateTime.fromMillisecondsSinceEpoch(at),
        room: room,
      );
    }
    if (loaded) await room.postLoad();
    return room;
  }

  Map<String, Object?> build([
    HomeWidgetPrivacy privacy = HomeWidgetPrivacy.full,
  ]) => buildHomeWidgetSnapshot(
    accounts: [(client: client, index: PersonChatIndex.empty)],
    l10n: L10nDe(),
    privacy: privacy,
    light: FluffyThemes.colorSchemeOf(Brightness.light, seed),
    dark: FluffyThemes.colorSchemeOf(Brightness.dark, seed),
    now: now,
  ).toJson(now: now);

  List<Map> chats(Map<String, Object?> json) =>
      (json['chats'] as List).cast<Map>();

  test('Gleiche Felder wie die gemeinsame Beispieldatei', () async {
    final space = await room('familie', name: 'Familie');
    state(space, EventTypes.RoomCreate, {'type': 'm.space'});
    await room('a', at: 1000, count: 2);
    final json = build();
    final fixture =
        jsonDecode(
              File(
                'test/fixtures/home_widgets/snapshot_v1.json',
              ).readAsStringSync(),
            )
            as Map;
    Set keys(Object? map) => (map as Map).keys.toSet();
    expect(keys(json), keys(fixture));
    expect(keys(json['strings']), keys(fixture['strings']));
    expect(json['strings'], fixture['strings']);
    for (final brightness in ['light', 'dark']) {
      final colors = (json['colors'] as Map)[brightness] as Map;
      expect(keys(colors), keys((fixture['colors'] as Map)[brightness]));
      expect(colors.values, everyElement(matches(r'^#[0-9A-F]{6}$')));
    }
    expect(keys(json['unread']), keys(fixture['unread']));
    expect(
      keys((json['chats'] as List).first),
      keys((fixture['chats'] as List).first),
    );
    expect(
      keys((json['spaces'] as List).first),
      keys((fixture['spaces'] as List).first),
    );
  });

  test('Neueste zuerst, Ungelesene gezählt, Archiv und leere Räume', () async {
    await room('alt', at: 1000, count: 3);
    await room('leer');
    await room('neu', at: 3000);
    final archived = await room('archiv', at: 9000, count: 1);
    archived.roomAccountData['m.tag'] = BasicEvent(
      type: 'm.tag',
      content: {
        'tags': {kArchiveTag: <String, Object?>{}},
      },
    );
    final json = build();
    expect(chats(json).map((r) => r['title']), ['neu', 'alt', 'leer']);
    expect(chats(json).map((r) => r['unread']), [0, 3, 0]);
    expect(json['unread'], {
      'chats': 1,
      'mentions': 0,
      'rooms': ['home_widget_test|!alt:x'],
      // Ohne Regeln für Mitteilungen belegt die Nachricht nichts.
      'times': {'home_widget_test|!alt:x': null},
    });
  });

  test('Gelesen belegt nur eine Nachricht, die der Server meldet', () async {
    await client.init(
      newToken: 'token',
      newUserID: UserId('@denny:x'),
      newHomeserver: Uri.parse('https://x'),
      newDeviceName: 'Test',
      newDeviceID: DeviceId('TEST'),
      waitForFirstSync: false,
    );
    client.backgroundSync = false;
    addTearDown(client.dispose);
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'a',
        accountData: [
          BasicEvent(
            type: 'm.push_rules',
            content: {
              'global': {
                'underride': [
                  {
                    'rule_id': '.m.rule.message',
                    'default': true,
                    'enabled': true,
                    'conditions': [
                      {
                        'kind': 'event_match',
                        'key': 'type',
                        'pattern': 'm.room.message',
                      },
                    ],
                    'actions': ['notify'],
                  },
                ],
              },
            },
          ),
        ],
      ),
    );
    await room('neu', at: 3000, count: 2);
    await room('gelesen', at: 2000);
    final marked = await room('markiert', at: 1000);
    marked.roomAccountData['m.marked_unread'] = BasicEvent(
      type: 'm.marked_unread',
      content: {'unread': true},
    );
    expect((build()['unread'] as Map)['times'], {
      'home_widget_test|!neu:x': 3000,
      'home_widget_test|!markiert:x': null,
    });
  });

  test('Je Filter die neuesten: ein ruhiger Space bleibt nicht leer', () async {
    final space = await room('ruhig', name: 'Ruhig');
    state(space, EventTypes.RoomCreate, {'type': 'm.space'});
    state(space, EventTypes.SpaceChild, {
      'via': ['x'],
    }, '!uralt:x');
    await room('uralt', at: 1);
    for (var i = 0; i < 40; i++) {
      await room('laut$i', at: 1000 + i);
    }
    final json = build();
    const filter = 'space:home_widget_test|!ruhig:x';
    expect((json['filters'] as List).last, {'id': filter, 'title': 'Ruhig'});
    expect(chats(json).length, homeWidgetChatsPerFilter + 1);
    expect(chats(json).last['filters'], [filter]);
  });

  test('Keine Vorschau bei selbstlöschend, einmal lesen, ungeladen', () async {
    await room('offen', at: 4000);
    final timer = await room('timer', at: 3000);
    state(timer, disappearingTimerStateType, {
      'type': 'after_send',
      'timer': 86400000,
    });
    await room(
      'einmal',
      at: 2000,
      content: {
        'msgtype': 'm.text',
        'body': 'geheim',
        deleteOnReadContentKey: true,
      },
    );
    await room('ungeladen', at: 1000, loaded: false);
    final rows = chats(build());
    expect(rows.first['preview'], endsWith('Text'));
    expect(rows.skip(1).map((r) => r['preview']), everyElement(isNull));
    expect(rows.map((r) => r['noPreviewRooms']), [
      isEmpty,
      ['!timer:x'],
      ['!einmal:x'],
      ['!ungeladen:x'],
    ]);
  });

  test(
    '„Nur Namen“ und „Nur Zahlen“ schreiben nichts darüber hinaus',
    () async {
      await room(
        'Laura',
        at: 1000,
        count: 1,
        content: {'msgtype': 'm.text', 'body': 'Geheimnis'},
      );
      final names = build(HomeWidgetPrivacy.names);
      expect(chats(names).single['title'], 'Laura');
      expect(jsonEncode(names), isNot(contains('Geheimnis')));

      final counts = build(HomeWidgetPrivacy.counts);
      expect((counts['unread'] as Map)['chats'], 1);
      expect(counts['chats'], isEmpty);
      // Die Raum-ID bleibt für die Nachträge, der Name nicht.
      expect(
        jsonEncode({...counts, 'unread': null}),
        isNot(anyOf(contains('Laura'), contains('Geheimnis'))),
      );
    },
  );

  test('Abgemeldet bleiben nur Farben und Texte', () {
    final json = buildHomeWidgetSnapshot(
      accounts: const [],
      l10n: L10nDe(),
      privacy: HomeWidgetPrivacy.full,
      light: FluffyThemes.colorSchemeOf(Brightness.light, seed),
      dark: FluffyThemes.colorSchemeOf(Brightness.dark, seed),
      now: now,
    ).toJson(now: now);
    expect(json.keys, {
      'version',
      'generatedAt',
      'state',
      'locale',
      'colors',
      'strings',
    });
    expect(json['state'], 'loggedOut');
  });

  test('Tage bis zum Geburtstag', () {
    int days(int month, int day, DateTime from) =>
        ContactBirthday(month: month, day: day).daysUntil(from);
    expect(days(12, 25, now), 0);
    expect(days(12, 24, now), 364);
    expect(days(1, 1, now), 7);
    // 2027 hat keinen 29. Februar, gefeiert wird am 28.
    expect(days(2, 29, DateTime(2027, 2, 27)), 1);
    expect(days(2, 29, DateTime(2028, 2, 27)), 2);
  });
}
