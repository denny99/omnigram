import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/suggestions/suggestion_chips.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../presentation/presentation_test_utils.dart';

void main() {
  late Client client;
  late Room room;
  setUpAll(() async {
    client = await presentationTestClient('chips_test');
    room = Room(id: RoomId('!c:x'), client: client);
  });

  testWidgets('Tipp auf eine Option schickt Text und Markierung', (
    tester,
  ) async {
    final offer = ev(room, '@bot:x', {
      'msgtype': 'm.text',
      'body': 'Was tut ihr?\n1. Über die Brücke\n2. Warten',
      PresentationKeys.suggestions: {
        'id': '17',
        'entries': [
          {
            'for': null,
            'ask': 'Was tut ihr?',
            'options': ['Über die Brücke', 'Warten'],
          },
        ],
      },
    });
    final sent = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SuggestionChips(
            room: room,
            events: [offer],
            onSend: (room, content) async => sent.add(content),
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Was tut ihr?'), findsOneWidget);
    expect(find.bySemanticsLabel('Antworten: Warten'), findsOneWidget);
    await tester.tap(find.text('Warten'));
    await tester.pump();
    expect(sent.single, {
      'msgtype': 'm.text',
      'body': 'Warten',
      PresentationKeys.suggestionReply: {'id': '17', 'entry': 0, 'option': 2},
    });
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Warten'), findsNothing);
  });

  testWidgets('Angebot der SL in einer fremden Gruppe schickt die Zahl', (
    tester,
  ) async {
    final offer = ev(room, '@signal_denny:y', {
      'msgtype': 'm.text',
      'body':
          'SL: Was tut ihr?\n1. Über die Brücke\n2. Warten\n(Zahl oder eigene Worte)',
    });
    final sent = <Map<String, Object?>>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SuggestionChips(
            room: room,
            events: [offer],
            onSend: (room, content) async => sent.add(content),
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Was tut ihr?'), findsOneWidget);
    await tester.tap(find.text('Warten'));
    await tester.pump();
    expect(sent.single, {'msgtype': 'm.text', 'body': '2'});
  });

  testWidgets('Lange Optionen stehen in einer Zeile, die waagerecht scrollt', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const options = [
      'Wir schleichen leise über die alte Hängebrücke',
      'Wir warten im Schatten der Felsen auf die Nacht',
      'Wir rufen laut nach dem Fährmann am anderen Ufer',
      'Wir kehren um und suchen einen anderen Weg',
    ];
    final offer = ev(room, '@bot:x', {
      'msgtype': 'm.text',
      'body': 'Was tut ihr?',
      PresentationKeys.suggestions: {
        'id': '18',
        'entries': [
          {'for': null, 'ask': 'Was tut ihr?', 'options': options},
        ],
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SuggestionChips(
                room: room,
                events: [offer],
                onSend: (room, content) async {},
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final row = find.byKey(const Key('suggestion_row'));
    expect(row, findsOneWidget);
    expect(
      tester.widget<SingleChildScrollView>(row).scrollDirection,
      Axis.horizontal,
    );
    // Alle Chips auf derselben Höhe: eine Zeile, nicht vier.
    final tops = {
      for (final chip in tester.widgetList(find.byType(ActionChip)))
        tester.getTopLeft(find.byWidget(chip)).dy,
    };
    expect(tops, hasLength(1));
    // Rechts kommt mehr: der Rand blendet aus.
    expect(find.byType(ShaderMask), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('suggestion_chips'))).height,
      lessThan(844 * 0.15 + 12),
    );
  });

  testWidgets('Die Zeile bleibt am Ende stehen, statt zurückzuspringen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const options = [
      'Wir schleichen leise über die alte Hängebrücke',
      'Wir warten im Schatten der Felsen auf die Nacht',
      'Wir rufen laut nach dem Fährmann am anderen Ufer',
      'Wir kehren um und suchen einen anderen Weg',
    ];
    final offer = ev(room, '@bot:x', {
      'msgtype': 'm.text',
      'body': 'Was tut ihr?',
      PresentationKeys.suggestions: {
        'id': '19',
        'entries': [
          {'for': null, 'ask': 'Was tut ihr?', 'options': options},
        ],
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SuggestionChips(
                room: room,
                events: [offer],
                onSend: (room, content) async {},
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final row = find.byKey(const Key('suggestion_row'));
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(of: row, matching: find.byType(Scrollable)),
        )
        .position;
    // Mit dem Finger bis ganz ans Ende wischen.
    for (var i = 0; i < 10; i++) {
      await tester.drag(row, const Offset(-300, 0));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final max = position().maxScrollExtent;
    expect(max, greaterThan(0));
    expect(position().pixels, max);
    // Noch ein paar Bilder später steht sie immer noch dort.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(position().pixels, max);
    // Die Maske bleibt im Baum, nur ihr Verlauf wechselt.
    expect(find.byType(ShaderMask), findsOneWidget);
  });
}
