// ignore_for_file: depend_on_referenced_packages

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fluffychat/home_widgets/home_widget_builder.dart';
import 'package:fluffychat/home_widgets/home_widget_push.dart';
import 'package:fluffychat/home_widgets/home_widget_writer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Client client;
  var reloads = 0;
  final now = DateTime(2026, 12, 25, 21);

  setUpAll(() async {
    client = Client(
      'writer_test',
      database: await MatrixSdkDatabase.init(
        'writer_test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  });
  setUp(() {
    dir = Directory.systemTemp.createTempSync('home_widgets');
    reloads = 0;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  HomeWidgetWriter writer({Uint8List? image}) => HomeWidgetWriter(
    dir,
    reload: () async => reloads++,
    loadAvatar: (_) async => image,
  );

  HomeWidgetAvatar avatar(String id) =>
      HomeWidgetAvatar(client, mxc: Uri.parse('mxc://x/$id'));

  HomeWidgetSnapshot snapshot({
    String title = 'Laura',
    int time = 1000,
    HomeWidgetAvatar? image,
  }) => HomeWidgetSnapshot(
    {
      'state': 'ready',
      'chats': [
        {
          'client': 'a',
          'roomIds': ['!laura:x'],
          'title': title,
          'time': time,
          'network': 'signal',
          'avatar': image?.fileName,
        },
      ],
    },
    avatars: {?image?.fileName: ?image},
  );

  Map read() =>
      jsonDecode(File('${dir.path}/snapshot.json').readAsStringSync()) as Map;

  test('Schreibt nur bei Änderung oder wenn der Stand alt ist', () async {
    final w = writer();
    await w.write(snapshot(), now: now);
    await w.write(snapshot(), now: now.add(const Duration(minutes: 1)));
    expect(reloads, 1);
    expect(read()['generatedAt'], now.millisecondsSinceEpoch);
    await w.write(snapshot(title: 'L.'), now: now);
    expect(reloads, 2);
    await w.write(
      snapshot(title: 'L.'),
      now: now.add(const Duration(minutes: 20)),
    );
    expect(reloads, 3);
    expect(
      dir.listSync().map((f) => f.path),
      everyElement(isNot(endsWith('.tmp'))),
    );
    expect(File('${dir.path}/logos/signal.png').existsSync(), isTrue);
  });

  test(
    'Ein neuer Stand löscht, was die Widgets als gelesen erkannten',
    () async {
      final reads = File('${dir.path}/reads.json')..writeAsStringSync('{}');
      await writer().write(snapshot(), now: now);
      expect(reads.existsSync(), isFalse);
    },
  );

  test('Bilder stehen erst in der Datei, wenn es sie gibt', () async {
    final image = avatar('eins');
    await writer().write(snapshot(image: image), now: now);
    expect(((read()['chats'] as List).first as Map)['avatar'], isNull);

    final w = writer(image: Uint8List.fromList([1, 2, 3]));
    await w.write(snapshot(image: image), now: now);
    expect(((read()['chats'] as List).first as Map)['avatar'], image.fileName);
    final file = File('${dir.path}/avatars/${image.fileName}');
    expect(file.readAsBytesSync(), [1, 2, 3]);

    await w.write(snapshot(), now: now);
    expect(file.existsSync(), isFalse);
  });

  test(
    'Ein Push landet in der Datei, der nächste volle Stand danach auch',
    () async {
      final w = writer();
      await w.write(snapshot(), now: now);
      await w.applyPush(
        const HomeWidgetPush(
          client: 'a',
          roomId: '!laura:x',
          time: 2000,
          title: 'Laura',
          preview: 'Hallo',
        ),
      );
      Map row() => (read()['chats'] as List).single as Map;
      // Ohne Datenschutz-Stand im Snapshot keine Vorschau.
      expect(
        (row()['unread'], row()['preview'], row()['time']),
        (1, null, 2000),
      );
      expect(reloads, 2);

      await w.write(snapshot(), now: now);
      expect(row()['time'], 1000);
      expect(reloads, 3);
    },
  );

  test('Räumt nur Nachträge weg, die der Snapshot schon kennt', () async {
    final pushes = Directory('${dir.path}/pushes')..createSync();
    void push(String name, String room, int time) =>
        File('${pushes.path}/$name.json').writeAsStringSync(
          jsonEncode({
            'version': 1,
            'client': 'a',
            'roomId': room,
            'eventId': '\$$name',
            'time': time,
          }),
        );
    final ms = now.millisecondsSinceEpoch;
    push('bekannt', '!laura:x', ms - 5000);
    push('neuer', '!laura:x', ms - 1000);
    push('fremd', '!fremd:x', ms - 1000);
    push('uralt', '!laura:x', ms - const Duration(days: 2).inMilliseconds);
    File('${pushes.path}/kaputt.json').writeAsStringSync('{');

    final w = writer();
    await w.write(snapshot(time: ms - 5000), now: now);
    expect(pushes.listSync().map((f) => f.uri.pathSegments.last), [
      'neuer.json',
    ]);

    // Abgemeldet bleibt nichts liegen.
    await w.write(const HomeWidgetSnapshot({'state': 'loggedOut'}), now: now);
    expect(pushes.listSync(), isEmpty);
  });
}
