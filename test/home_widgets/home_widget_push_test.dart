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
    expect(chats.take(4).map((row) => row['id']), expected['order']);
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
  });

  test('Zweimal dieselben Nachträge zählen nicht doppelt', () {
    final once = applyHomeWidgetPushes(snapshot, pushes);
    expect(applyHomeWidgetPushes(once, pushes.take(4)), same(once));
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
