// ignore_for_file: depend_on_referenced_packages, invalid_use_of_internal_member

import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/home_widgets/home_widget_builder.dart';
import 'package:fluffychat/home_widgets/home_widget_sections.dart';
import 'package:fluffychat/home_widgets/home_widget_tables.dart';
import 'package:fluffychat/l10n/l10n_de.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/teamspeak_join_button.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Client client;
  final l10n = L10nDe();
  final now = DateTime(2026, 12, 25, 21);
  final fixture =
      jsonDecode(
            File(
              'test/fixtures/home_widgets/snapshot_v1.json',
            ).readAsStringSync(),
          )
          as Map;

  setUp(() async {
    client = Client(
      'sections_test',
      database: await MatrixSdkDatabase.init(
        'sections_test',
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
    Map<String, Object?> content, {
    String sender = '@a:x',
  }) => room.setState(
    StrippedStateEvent(
      type: type,
      content: content,
      senderId: UserId(sender),
      stateKey: '',
    ),
  );

  Room room(String id, {String? direct, int at = 1000, String body = 'x'}) {
    final room = Room(
      id: RoomId('!$id:x'),
      client: client,
      membership: Membership.join,
    );
    client.rooms.add(room);
    state(room, EventTypes.RoomName, {'name': id});
    if (direct != null) {
      final content = {...?client.accountData['m.direct']?.content};
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          ...content,
          direct: [room.id],
        },
      );
    }
    room.lastEvent = Event(
      type: EventTypes.Message,
      content: {'msgtype': 'm.text', 'body': body},
      eventId: EventId('\$$id'),
      senderId: UserId(direct ?? '@b:x'),
      originServerTs: DateTime.fromMillisecondsSinceEpoch(at),
      room: room,
    );
    return room;
  }

  List<HomeWidgetAccount> accounts() => [
    (client: client, index: PersonChatIndex.empty),
  ];
  Set<Object?> keys(Object? map) => (map as Map).keys.toSet();
  Map first(Object? list) => (list as List).first as Map;

  test('Wer spielt: das Spiel aus dem Thema, Spielende zuerst', () {
    room('Sam', direct: '@steam_1:x', at: 9000);
    state(room('Robin', direct: '@steam_2:x'), EventTypes.RoomTopic, {
      'topic': ' Counter-Strike 2 ',
    });
    room('Laura', direct: '@whatsapp_3:x');
    final gaming = homeWidgetGaming(accounts(), l10n, now, (_) => null)!;
    final friends = (gaming['friends'] as List).cast<Map>();
    expect(friends.map((f) => (f['title'], f['game'])), [
      ('Robin', 'Counter-Strike 2'),
      ('Sam', null),
    ]);
    expect(keys(gaming), keys(fixture['gaming']));
    expect(keys(friends.first), keys(first(fixture['gaming']['friends'])));
  });

  test('TeamSpeak: nur vom Bot der Bridge, leere Kanäle fehlen', () {
    final tavern = room('Taverne');
    state(tavern, HomeWidgetStateTypes.teamspeakClients, {
      'clients': ['Robin', 'Alex'],
    }, sender: '@teamspeakbot:x');
    state(tavern, teamspeakChannelStateType, {
      'url': 'ts3server://ts.x?cid=4',
    }, sender: '@teamspeakbot:x');
    state(room('Leer'), HomeWidgetStateTypes.teamspeakClients, {
      'clients': <String>[],
    }, sender: '@teamspeakbot:x');
    state(room('Falsch'), HomeWidgetStateTypes.teamspeakClients, {
      'clients': ['Mallory'],
    }, sender: '@mallory:x');
    final gaming = homeWidgetGaming(accounts(), l10n, now, (_) => null)!;
    final channel = (gaming['voice'] as List).single as Map;
    expect(channel['people'], ['Robin', 'Alex']);
    expect(channel['joinUrl'], 'ts3server://ts.x?cid=4');
    expect(keys(channel), keys(first(fixture['gaming']['voice'])));
  });

  test('Spieltisch: Helden vor Gegnern, wenig Leben markiert', () {
    final table = room('Das Ödland');
    state(table, EventTypes.RoomPowerLevels, {
      'users': {'@dndstudiobot:x': 100},
    });
    const bot = '@dndstudiobot:x';
    state(table, PresentationTypes.marker, {
      'version': 1,
      'kind': 'dnd-studio',
      'presenters': [bot],
      'ghost_prefix': '@dndstudio_',
    }, sender: bot);
    state(table, PresentationTypes.status, {
      'entries': {
        'Wolf': {'foe': true},
        'Lia': {
          'values': {'HP': '4/19', 'Mana': '1/20'},
          'conditions': ['vergiftet'],
        },
      },
    }, sender: bot);
    state(table, PresentationTypes.spotlight, {
      'who': 'Lia',
      'ask': 'Wahrnehmung',
    }, sender: bot);
    // Nicht von der Spielleitung: zählt nicht.
    state(table, PresentationTypes.table, {
      'paused': true,
    }, sender: '@mallory:x');
    final json = homeWidgetTables(
      accounts(),
      const [],
      l10n,
      withText: true,
    ).single;
    expect(json['kind'], 'stage');
    expect(json['title'], 'Das Ödland');
    expect(json['paused'], isFalse);
    expect(json['spotlight'], {'who': 'Lia', 'ask': 'Wahrnehmung'});
    final heroes = (json['heroes'] as List).cast<Map>();
    expect(heroes.map((h) => h['name']), ['Lia', 'Wolf']);
    expect((heroes.first['values'] as List).map((v) => (v as Map)['low']), [
      true,
      false,
    ]);
    expect(keys(json), keys(fixture['table']));
    expect(keys(heroes.first), keys(first(fixture['table']['heroes'])));
  });

  test('Runde in einer fremden Gruppe: Szene, Angebot, letzte Worte', () async {
    final coup = room('Der Coup', at: 9000);
    await coup.postLoad();
    const gm = '@dndstudio_gm:x';
    var id = 0;
    Event event(String sender, Map<String, Object?> content) => Event(
      type: EventTypes.Message,
      content: content,
      eventId: EventId('\$e${id++}'),
      senderId: UserId(sender),
      originServerTs: DateTime.fromMillisecondsSinceEpoch(9000),
      room: coup,
    );
    Event text(String sender, String body) =>
        event(sender, {'msgtype': 'm.text', 'body': body});
    final scene = event(gm, {
      'msgtype': 'm.image',
      'body': 'Die Tiefgarage',
      'filename': 'bild.png',
    });
    final offer = text(
      gm,
      'Der Wachmann dreht sich um.\n\n1. Ablenken\n2. Rennen\n'
      '(Zahl oder eigene Worte)',
    );
    // Neueste zuerst.
    Map<String, Object?> table(List<Event> events, {bool withText = true}) =>
        homeWidgetTables(
          accounts(),
          [HomeWidgetChatTable.of(coup, events)],
          l10n,
          withText: withText,
        ).single;

    final open = table([offer, scene]);
    expect(open['kind'], 'chat');
    expect(open['scene'], 'Die Tiefgarage');
    expect(open['line'], 'Der Wachmann dreht sich um.');
    expect(open['offer'], {
      'options': ['Ablenken', 'Rennen'],
    });
    expect(keys(open), keys((fixture['tables'] as List)[1]));

    // Beantwortet: kein Angebot mehr, aber die Frage bleibt das Letzte.
    final answered = table([text('@signal_lukas:x', '2'), offer, scene]);
    expect(answered['offer'], isNull);
    expect(answered['line'], 'Der Wachmann dreht sich um.');

    // „Eli:“ sagt nur, wer wählt: Dann gilt der Text davor.
    final eli = table([
      text(gm, 'Eli:\n1. Warten\n2. Gehen\n(Zahl oder eigene Worte)'),
      text(gm, 'Das Licht flackert.'),
    ]);
    expect(eli['line'], 'Das Licht flackert.');
    expect(eli['offer'], {
      'options': ['Warten', 'Gehen'],
    });

    final names = table([offer, scene], withText: false);
    expect(names['title'], 'Der Coup');
    expect((names['scene'], names['line']), (null, null));
    expect(names['offer'], {'options': isEmpty});
  });

  test('Zuhause: Werte vom Bot, Meldung ohne Text bei „Nur Namen“', () async {
    final house = room('Zuhause', direct: '@zuhause_haus:x');
    state(house, HomeWidgetStateTypes.home, {
      'updated': 5,
      'pv_watts': 3200,
      'battery_percent': null,
      'lights_on': ['Küche', 3],
      'climate': [
        {'name': 'Bad', 'current': '21.5', 'target': '22'},
        'Unsinn',
      ],
    }, sender: '@zuhausebot:x');
    final server = room(
      'Server',
      direct: '@zuhause_server:x',
      body: 'Backup\nfertig',
    );
    await server.postLoad();
    final json = homeWidgetHome(accounts(), withText: true)!;
    expect(json['notice'], containsPair('text', 'Backup fertig'));
    expect(json['status'], {
      'updatedAt': 5,
      'pvWatts': 3200,
      'batteryPercent': null,
      'lightsOn': ['Küche'],
      'coversOpen': isEmpty,
      'climate': [
        {'name': 'Bad', 'current': 21.5, 'target': 22},
      ],
      'exposed': isEmpty,
    });
    expect(keys(json), keys(fixture['home']));
    expect(keys(json['notice']), keys(fixture['home']['notice']));
    expect(keys(json['status']), keys(fixture['home']['status']));
    expect(
      homeWidgetHome(accounts(), withText: false)!['notice'],
      containsPair('text', null),
    );

    state(house, HomeWidgetStateTypes.home, {'pv_watts': 1}, sender: '@m:x');
    expect(homeWidgetHome(accounts(), withText: true)!['status'], isNull);
  });

  test('Netze: getrennt, verbunden, ungenutzt', () {
    NetworkOverview overview(List<String> states, {Object? error}) =>
        NetworkOverview(
          spec: networkSpecs.first,
          accounts: [
            for (final state in states)
              NetworkAccount(id: '1', title: '1', state: state),
          ],
          error: error,
          checkedAt: now,
        );
    Map? network(NetworkOverview o) => homeWidgetNetwork(o, client, l10n);
    expect(network(overview(['CONNECTED']))!['state'], 'connected');
    expect(
      network(overview(['CONNECTED', 'BAD_CREDENTIALS']))!['state'],
      'disconnected',
    );
    expect(network(overview([], error: 'weg'))!['state'], 'unknown');
    expect(network(overview([])), isNull);
    expect(
      keys(network(overview(['CONNECTED']))),
      keys(first(fixture['networks'])),
    );
  });
}
