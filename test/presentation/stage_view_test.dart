import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_host.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:fluffychat/presentation/stage_weather.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

/// Ein Controller ohne Timeline: die Tests setzen die Felder selbst.
class FakeStage extends PresentationController {
  FakeStage(super.room);

  void push() => notifyListeners();
}

Widget _picture(BuildContext context, Event e) =>
    SizedBox.expand(key: ValueKey('pic-${e.eventId}'));

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
  locale: const Locale('de'),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
      child: Scaffold(body: child),
    ),
  ),
);

Widget _stage(FakeStage c, {bool reduced = false}) => _app(
  PresentationStage(controller: c, pictureBuilder: _picture),
  reduced: reduced,
);

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await presentationTestClient('stage_view_test');
  });
  setUp(() => room = presentationRoom(client));

  StageState picture(String id, {String? title, String? weather}) => StageState(
    kind: StageKind.picture,
    pictureEvent: ev(room, bot, {
      'msgtype': MessageTypes.Image,
      'body': title ?? 'bild.png',
      'url': 'mxc://x/$id',
    }, id: id),
    sceneEventId: id,
    changeEventId: id,
    sceneChanged: true,
    title: title,
    weather: weather,
  );

  final weatherPainter = find.byWidgetPredicate(
    (w) => w is CustomPaint && w.painter is WeatherPainter,
  );

  testWidgets('Bild: Bühne zeigt Bild, Titel und Ken Burns', (tester) async {
    final c = FakeStage(room)
      ..stage = picture('\$s1', title: 'Die Brücke von Archet');
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pic-\$s1')), findsOneWidget);
    expect(find.text('Die Brücke von Archet'), findsOneWidget);
    expect(find.byKey(PresentationStage.kenBurnsKey), findsOneWidget);
    expect(weatherPainter, findsNothing);
  });

  testWidgets('Bewegung reduzieren: kein Ken Burns', (tester) async {
    final c = FakeStage(room)..stage = picture('\$s1', title: 'Archet');
    await tester.pumpWidget(_stage(c, reduced: true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pic-\$s1')), findsOneWidget);
    expect(find.byKey(PresentationStage.kenBurnsKey), findsNothing);
  });

  testWidgets('still: kein Ken Burns', (tester) async {
    final c = FakeStage(room)
      ..stage = StageState(
        kind: StageKind.picture,
        pictureEvent: picture('\$s1').pictureEvent,
        sceneEventId: '\$s1',
        changeEventId: '\$s1',
        still: true,
      );
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PresentationStage.kenBurnsKey), findsNothing);
  });

  testWidgets('Textszene: Titel und Text groß, kein Bild', (tester) async {
    final c = FakeStage(room)
      ..stage = const StageState(
        kind: StageKind.text,
        sceneEventId: '\$t',
        changeEventId: '\$t',
        title: 'Kapitel 2',
        text: 'Der Nebel steigt.',
      );
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Kapitel 2'), findsOneWidget);
    expect(find.text('Der Nebel steigt.'), findsOneWidget);
    expect(find.byKey(PresentationStage.kenBurnsKey), findsNothing);
  });

  testWidgets('Wetter: Painter da und wieder weg', (tester) async {
    final c = FakeStage(room)..stage = picture('\$s1', weather: 'rain');
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    expect(weatherPainter, findsOneWidget);
    expect(
      (tester.widget<CustomPaint>(weatherPainter).painter! as WeatherPainter)
          .kind,
      'rain',
    );

    // Wetter aus: erst ausblenden (0,8 s), dann weg.
    c
      ..stage = picture('\$s1')
      ..push();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    expect(weatherPainter, findsNothing);
  });

  testWidgets('Vignette bei wenig Leben', (tester) async {
    final c = FakeStage(room)..stage = picture('\$s1');
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(PresentationStage.vignetteKey), findsNothing);
    c
      ..status = const StatusEntries([
        StatusEntry(name: 'Brór', values: {'TP': '4/22'}),
      ])
      ..push();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(PresentationStage.vignetteKey), findsOneWidget);
  });

  testWidgets('Spielleitung schreibt … und Pause', (tester) async {
    final c = FakeStage(room)..stage = picture('\$s1');
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Spielleitung schreibt …'), findsNothing);
    c
      ..gmTyping = true
      ..paused = true
      ..push();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Spielleitung schreibt …'), findsOneWidget);
    expect(find.text('Das Spiel ist pausiert'), findsOneWidget);
  });

  testWidgets('Die Pille sagt, woran die Spielleitung ist', (tester) async {
    final c = FakeStage(room)..stage = picture('\$s1');
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    c
      ..gmDoing = 'drawing'
      ..push();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Spielleitung malt ein Bild …'), findsOneWidget);
    c
      ..gmTyping = true
      ..gmDoing = 'speaking'
      ..push();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Spielleitung spricht …'), findsOneWidget);
    c
      ..gmTyping = false
      ..gmDoing = ''
      ..push();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(PresentationStage.typingKey), findsNothing);
  });

  testWidgets('Übergang title: Titelkarte, dann die Szene', (tester) async {
    final c = FakeStage(room)
      ..stage = picture('\$s1', title: 'Archet', weather: 'rain');
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 100));
    WeatherSim sim() =>
        (tester.widget<CustomPaint>(weatherPainter).painter! as WeatherPainter)
            .sim;
    final rain = sim();
    final next = picture('\$s2', title: 'Die Höhle');
    c
      ..stage = StageState(
        kind: next.kind,
        pictureEvent: next.pictureEvent,
        sceneEventId: next.sceneEventId,
        changeEventId: next.changeEventId,
        sceneChanged: true,
        transition: 'title',
        title: 'Die Höhle',
        weather: 'rain',
      )
      ..animateStage = true
      ..push();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(PresentationStage.titleCardKey), findsOneWidget);
    final pic = tester.element(find.byKey(const ValueKey('pic-\$s2')));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(find.byKey(PresentationStage.titleCardKey), findsNothing);
    expect(find.byKey(const ValueKey('pic-\$s1')), findsNothing);
    // Bild und Wetter bleiben dieselben Elemente: nichts lädt neu.
    expect(
      identical(tester.element(find.byKey(const ValueKey('pic-\$s2'))), pic),
      isTrue,
    );
    expect(identical(sim(), rain), isTrue);
  });

  testWidgets('Beim Öffnen kein Übergang, auch wenn er live kam', (
    tester,
  ) async {
    final s = picture('\$s2', title: 'Die Höhle');
    final c = FakeStage(room)
      ..stage = StageState(
        kind: s.kind,
        pictureEvent: s.pictureEvent,
        sceneEventId: s.sceneEventId,
        changeEventId: s.changeEventId,
        sceneChanged: true,
        transition: 'title',
        effect: 'flash',
        title: 'Die Höhle',
      )
      ..animateStage = true;
    await tester.pumpWidget(_stage(c));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(PresentationStage.titleCardKey), findsNothing);
    expect(find.byKey(const ValueKey('pic-\$s2')), findsOneWidget);
  });

  testWidgets('Tipp öffnet das Vollbild mit Untertitel', (tester) async {
    final c = FakeStage(room)..stage = picture('\$s1', title: 'Archet');
    c.line = PresentationMoment(
      const NarrationLine(LineBlock(who: 'Brór', seconds: 3), 'Wer da?'),
      ev(room, gm, {'msgtype': MessageTypes.Text, 'body': 'Wer da?'}),
      DateTime.now(),
      true,
    );
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            PresentationStageHost(
              room: room,
              controller: c,
              input: input,
              onSend: () async {},
              events: () => const <Event>[],
              pictureBuilder: _picture,
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(PresentationFullscreen), findsNothing);
    await tester.tap(find.byType(PresentationStage));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(PresentationFullscreen), findsOneWidget);
    expect(find.text('Wer da?'), findsOneWidget);
    expect(find.text('Brór'), findsOneWidget);
    // Nach der Lesezeit verschwindet der Untertitel.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Wer da?'), findsNothing);
  });

  testWidgets('Offene Tastatur klappt die Bühne auf die Titelleiste ein', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = FakeStage(room)..stage = picture('\$s1', title: 'Archet');
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      _app(
        Column(
          children: [
            PresentationStageHost(
              room: room,
              controller: c,
              input: input,
              onSend: () async {},
              events: () => const <Event>[],
              pictureBuilder: _picture,
            ),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(PresentationStage), findsOneWidget);
    expect(find.byKey(PresentationStageHost.barKey), findsNothing);
    // Höchstens 30 % der Höhe.
    expect(
      tester.getSize(find.byType(PresentationStage)).height,
      lessThanOrEqualTo(844 * 0.3),
    );

    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PresentationStage), findsNothing);
    expect(find.byKey(PresentationStageHost.barKey), findsOneWidget);
    expect(find.text('Archet'), findsOneWidget);

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PresentationStage), findsOneWidget);
    expect(find.byKey(PresentationStageHost.barKey), findsNothing);
  });
}
