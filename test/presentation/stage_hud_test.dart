import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_hud.dart';
import 'package:fluffychat/presentation/stage_layers.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

class FakeStage extends PresentationController {
  FakeStage(super.room);

  void push() => notifyListeners();
}

Widget _picture(BuildContext context, Event e) =>
    SizedBox.expand(key: ValueKey('pic-${e.eventId}'));

Widget _app(Widget child, {bool reduced = false, double width = 800}) =>
    MaterialApp(
      locale: const Locale('de'),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: Scaffold(
            body: Center(
              child: SizedBox(width: width, height: 450, child: child),
            ),
          ),
        ),
      ),
    );

Widget _stage(
  FakeStage c, {
  bool reduced = false,
  double width = 800,
  StagePicturePrecache? precache,
}) => _app(
  PresentationStage(
    controller: c,
    pictureBuilder: _picture,
    precache: precache,
    layers: stageLayers,
  ),
  reduced: reduced,
  width: width,
);

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await presentationTestClient('stage_hud_test');
  });
  setUp(() => room = presentationRoom(client));

  PresentationMoment<RollBlock> roll({bool live = true, String? id}) {
    const block = RollBlock(
      who: 'Brór',
      label: 'Wahrnehmung',
      dice: [
        RolledDie(sides: 20, value: 12),
        RolledDie(sides: 20, value: 5, kept: false),
      ],
      total: 14,
      ok: true,
      verdict: 'Erfolg',
    );
    final event = ev(room, bot, {
      'msgtype': MessageTypes.Notice,
      'body': '🎲 Brór – Wahrnehmung: 14 (Erfolg)',
    }, id: id);
    return PresentationMoment(block, event, DateTime.now(), live);
  }

  double resultOpacity(WidgetTester tester, String id) => tester
      .widget<AnimatedOpacity>(
        find.ancestor(
          of: find.byKey(StageDice.resultKey(id)),
          matching: find.byType(AnimatedOpacity),
        ),
      )
      .opacity;

  group('Würfel', () {
    testWidgets('flackern, dann Werte und Urteil, nach 8 s weg', (
      tester,
    ) async {
      final c = FakeStage(room);
      await tester.pumpWidget(_stage(c));
      await tester.pump(const Duration(milliseconds: 100));
      final r = roll(id: '\$r1');
      c
        ..roll = r
        ..push();
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$r1')), findsOneWidget);
      // Beim Flackern ist das Ergebnis noch unsichtbar.
      await tester.pump(const Duration(milliseconds: 500));
      expect(resultOpacity(tester, '\$r1'), 0);

      await tester.pump(r.block.flicker);
      await tester.pump(const Duration(milliseconds: 400));
      expect(resultOpacity(tester, '\$r1'), 1);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('Erfolg'), findsOneWidget);
      expect(find.text('Brór – Wahrnehmung'), findsOneWidget);
      final dropped = tester.widget<Text>(find.text('5'));
      expect(dropped.style?.decoration, TextDecoration.lineThrough);

      await tester.pump(StageDice.life);
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$r1')), findsNothing);
    });

    testWidgets('beim Öffnen gefundene Würfe: nichts', (tester) async {
      final c = FakeStage(room)..roll = roll(live: false, id: '\$alt');
      await tester.pumpWidget(_stage(c));
      await tester.pump(const Duration(milliseconds: 100));
      c.push();
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$alt')), findsNothing);
    });

    testWidgets('Bewegung reduzieren: sofort das Ergebnis', (tester) async {
      final c = FakeStage(room);
      await tester.pumpWidget(_stage(c, reduced: true));
      await tester.pump(const Duration(milliseconds: 100));
      c
        ..roll = roll(id: '\$r1')
        ..push();
      await tester.pump();
      expect(resultOpacity(tester, '\$r1'), 1);
      expect(find.text('12'), findsOneWidget);
      await tester.pump(StageDice.life);
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$r1')), findsNothing);
    });

    testWidgets('Würfe hintereinander stapeln sich', (tester) async {
      final c = FakeStage(room);
      await tester.pumpWidget(_stage(c));
      await tester.pump(const Duration(milliseconds: 100));
      c
        ..roll = roll(id: '\$r1')
        ..push();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      c
        ..roll = roll(id: '\$r2')
        ..push();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$r1')), findsOneWidget);
      expect(find.byKey(StageDice.rollKey('\$r2')), findsOneWidget);
      // Der ältere liegt klein über dem neuen.
      expect(
        tester.getTopLeft(find.byKey(StageDice.rollKey('\$r1'))).dy,
        lessThan(tester.getTopLeft(find.byKey(StageDice.rollKey('\$r2'))).dy),
      );
      // Der erste geht nach seinen 8 s, der zweite bleibt noch.
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$r1')), findsNothing);
      expect(find.byKey(StageDice.rollKey('\$r2')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.byKey(StageDice.rollKey('\$r2')), findsNothing);
    });
  });

  group('Werte', () {
    StatusEntries status() => StatusEntries.fromContent({
      'entries': {
        'Ork': {
          'values': {'TP': '9/9'},
          'foe': true,
        },
        'Brór, Sohn des Bram': {
          'values': {'TP': '18/22'},
          'conditions': ['vergiftet'],
        },
        'Lúthiel': {
          'values': {'TP': '3/20'},
        },
      },
    });

    testWidgets('Helden zuerst, Gegner unter dem Strich', (tester) async {
      final c = FakeStage(room)..status = status();
      await tester.pumpWidget(_stage(c));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(StageStatus.toggleKey), findsNothing);
      expect(find.text('TP 18/22'), findsOneWidget);
      expect(find.text('vergiftet'), findsOneWidget);
      double y(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(y('Brór'), lessThan(y('Lúthiel')));
      expect(y('Lúthiel'), lessThan(y('Gegner')));
      expect(y('Gegner'), lessThan(y('Ork')));
      // Oben links.
      expect(
        tester.getTopLeft(find.byKey(StageStatus.listKey)).dx,
        lessThan(20),
      );
    });

    testWidgets('Telefon: zu einem Knopf zugeklappt, auf und zu', (
      tester,
    ) async {
      final c = FakeStage(room)..status = status();
      await tester.pumpWidget(_stage(c, width: 380));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(StageStatus.listKey), findsNothing);
      await tester.tap(find.byKey(StageStatus.toggleKey));
      await tester.pump();
      expect(find.byKey(StageStatus.listKey), findsOneWidget);
      expect(find.text('TP 3/20'), findsOneWidget);
      await tester.tap(find.byTooltip('Werte ausblenden'));
      await tester.pump();
      expect(find.byKey(StageStatus.listKey), findsNothing);
      expect(find.byKey(StageStatus.toggleKey), findsOneWidget);
    });

    testWidgets('ohne Werte: nichts', (tester) async {
      final c = FakeStage(room);
      await tester.pumpWidget(_stage(c, width: 380));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(StageStatus.toggleKey), findsNothing);
      expect(find.byKey(StageStatus.listKey), findsNothing);
    });
  });

  group('Spotlight', () {
    testWidgets('Pille mit Name und Frage, leer = weg', (tester) async {
      final c = FakeStage(room);
      await tester.pumpWidget(_stage(c));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(StageSpotlight.pillKey), findsNothing);
      c
        ..spotlight = const Spotlight(
          who: 'Brór, Sohn des Bram',
          ask: 'Was tust du?',
        )
        ..push();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(StageSpotlight.pillKey), findsOneWidget);
      expect(find.text('Brór ist dran'), findsOneWidget);
      expect(find.text('Was tust du?'), findsOneWidget);
      c
        ..spotlight = const Spotlight()
        ..push();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(StageSpotlight.pillKey), findsNothing);
    });
  });

  group('Vorladen', () {
    StageState picture(String id) => StageState(
      kind: StageKind.picture,
      pictureEvent: ev(room, bot, {
        'msgtype': MessageTypes.Image,
        'body': 'bild.png',
        'url': 'mxc://x/$id',
      }, id: id),
      sceneEventId: id,
      changeEventId: id,
      sceneChanged: true,
    );

    testWidgets('Übergang erst, wenn das Bild geladen ist', (tester) async {
      final loading = <String>[];
      var done = Completer<void>();
      final c = FakeStage(room)..stage = picture('\$s1');
      await tester.pumpWidget(
        _stage(
          c,
          precache: (context, e) {
            loading.add(e.eventId);
            return done.future;
          },
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      c
        ..stage = picture('\$s2')
        ..animateStage = true
        ..push();
      await tester.pump(const Duration(seconds: 1));
      expect(loading, ['\$s2']);
      // Noch nicht geladen: die alte Szene steht allein.
      expect(find.byKey(const ValueKey('pic-\$s1')), findsOneWidget);
      expect(find.byKey(const ValueKey('pic-\$s2')), findsNothing);
      // Eine weitere Meldung (der echte Controller setzt animateStage dann
      // wieder auf false) wartet mit.
      c
        ..animateStage = false
        ..push();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('pic-\$s1')), findsOneWidget);
      expect(find.byKey(const ValueKey('pic-\$s2')), findsNothing);

      done.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Mitten im Überblenden: beide.
      expect(find.byKey(const ValueKey('pic-\$s1')), findsOneWidget);
      expect(find.byKey(const ValueKey('pic-\$s2')), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byKey(const ValueKey('pic-\$s1')), findsNothing);
      expect(find.byKey(const ValueKey('pic-\$s2')), findsOneWidget);
      done = Completer<void>();
    });

    testWidgets('lädt es zu lange, kommt der Übergang nach 4 s trotzdem', (
      tester,
    ) async {
      final never = Completer<void>();
      final c = FakeStage(room)..stage = picture('\$s1');
      await tester.pumpWidget(
        _stage(c, precache: (context, e) => never.future),
      );
      await tester.pump(const Duration(milliseconds: 100));
      c
        ..stage = picture('\$s2')
        ..animateStage = true
        ..push();
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(const ValueKey('pic-\$s2')), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('pic-\$s2')), findsOneWidget);
    });
  });
}
