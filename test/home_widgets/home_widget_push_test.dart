import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/home_widgets/home_widget_push.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _load(String name) => Map<String, Object?>.from(
  jsonDecode(File('test/fixtures/home_widgets/$name').readAsStringSync())
      as Map,
);

void main() {
  late Map<String, Object?> snapshot;
  late List<HomeWidgetPush> pushes;
  late Map expected;

  setUp(() {
    snapshot = _load('snapshot_v1.json');
    final fixture = _load('pushes_v1.json');
    pushes = [
      for (final json in fixture['pushes'] as List)
        HomeWidgetPush.fromJson(json)!,
    ];
    expected = fixture['expected'] as Map;
  });

  test('Nachträge wie in der gemeinsamen Beispieldatei', () {
    final result = applyHomeWidgetPushes(snapshot, pushes);
    final chats = (result['chats'] as List).cast<Map>();
    final unread = result['unread'] as Map;
    expect(unread['chats'], expected['unread']['chats']);
    expect(unread['mentions'], expected['unread']['mentions']);
    expect(
      chats.take((expected['order'] as List).length).map((row) => row['id']),
      expected['order'],
    );
    for (final MapEntry(:key, :value) in (expected['rows'] as Map).entries) {
      final row = chats.singleWhere((row) => row['id'] == key);
      for (final field in (value as Map).entries) {
        expect(row[field.key], field.value, reason: '$key ${field.key}');
      }
    }
    expect(
      (result['people'] as List).map((row) => (row as Map)['id']),
      expected['people'],
    );
    expect({
      for (final space in (result['spaces'] as List).cast<Map>())
        space['id']: space['unread'],
    }, expected['spaces']);
    expect((result['table'] as Map)['updatedAt'], expected['tableUpdatedAt']);
    expect([
      for (final table in (result['tables'] as List).cast<Map>())
        [
          table['title'],
          table['updatedAt'],
          table['unread'],
          table['line'],
          table['offer'] != null,
        ],
    ], expected['tables']);
  });

  test('Die Kachel des Space zählt mit, beim Schreiben und beim Lesen', () {
    int familie(Map<String, Object?> json) =>
        ((json['spaces'] as List).first as Map)['unread'] as int;
    expect(familie(snapshot), 2);
    // Mara ist schon ungelesen: kein weiterer Chat.
    expect(familie(applyHomeWidgetPushes(snapshot, pushes)), 2);

    final read = applyHomeWidgetRead(
      snapshot,
      'omnigram',
      (id) => id.contains('mara'),
    );
    expect(familie(read), 1);
    expect(familie(applyHomeWidgetPushes(read, pushes)), 2);
  });

  test('Zweimal dieselben Nachträge zählen nicht doppelt', () {
    final once = applyHomeWidgetPushes(snapshot, pushes);
    expect(applyHomeWidgetPushes(once, pushes.take(4)), same(once));
  });

  test('Anderswo gelesen: die Zeile ist es erst mit allen Räumen', () {
    Map row(Map<String, Object?> json) => (json['chats'] as List)
        .cast<Map>()
        .firstWhere((row) => row['title'] == 'Mara Beispiel');

    final one = applyHomeWidgetRead(
      snapshot,
      'omnigram',
      (id) => id == '!wa-mara:example.org',
    );
    expect(row(one)['unread'], 2);
    expect((one['unread'] as Map)['chats'], 5);

    final both = applyHomeWidgetRead(
      snapshot,
      'omnigram',
      (id) => id.contains('mara'),
    );
    expect(row(both)['unread'], 0);
    expect((both['unread'] as Map)['chats'], 4);

    final all = applyHomeWidgetRead(snapshot, 'omnigram', (_) => true);
    expect(all['unread'], {
      'chats': 0,
      'mentions': 0,
      'rooms': isEmpty,
      'times': isEmpty,
    });

    expect(
      applyHomeWidgetRead(snapshot, 'omnigram-2', (_) => true),
      same(snapshot),
    );
  });

  test('Der Datenschutz-Stand entscheidet über Name und Vorschau', () {
    const push = HomeWidgetPush(
      client: 'omnigram',
      roomId: '!wa-mara:example.org',
      time: 1,
      title: 'Mara',
      preview: 'Hallo',
    );
    expect(push.allowedBy(snapshot).preview, 'Hallo');

    final names = push.allowedBy({...snapshot, 'privacy': 'names'});
    expect((names.title, names.preview), ('Mara', null));

    for (final privacy in ['counts', null]) {
      final none = push.allowedBy({...snapshot, 'privacy': privacy});
      expect((none.title, none.preview), (null, null));
    }

    HomeWidgetPush inRoom(String roomId) => HomeWidgetPush(
      client: 'omnigram',
      roomId: roomId,
      time: 1,
      preview: 'geheim',
    );
    // Selbstlöschend, und ein Raum, den der Snapshot nicht kennt.
    expect(
      inRoom('!signal-kim:example.org').allowedBy(snapshot).preview,
      isNull,
    );
    expect(inRoom('!fremd:example.org').allowedBy(snapshot).preview, isNull);
  });
}
