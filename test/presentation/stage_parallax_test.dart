import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_layers.dart';
import 'package:fluffychat/presentation/stage_map.dart';
import 'package:fluffychat/presentation/stage_parallax.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

class FakeStage extends PresentationController {
  FakeStage(super.room);

  void push() => notifyListeners();

  void live(StageState s) {
    stage = s;
    animateStage = true;
    push();
  }
}

Widget _picture(BuildContext context, Event e) =>
    SizedBox.expand(key: ValueKey('pic-${e.eventId}'));

Widget _stage(FakeStage c, {bool reduced = false}) => MaterialApp(
  locale: const Locale('de'),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: Builder(
    builder: (context) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
      child: Scaffold(
        body: Center(
          child: SizedBox(
            width: 800,
            height: 450,
            child: PresentationStage(
              controller: c,
              pictureBuilder: _picture,
              layers: stageLayers,
            ),
          ),
        ),
      ),
    ),
  ),
);

PresentationMedia _media(String name) => PresentationMedia({
  'url': 'mxc://x/$name',
  'info': {'w': 800, 'h': 400},
});

void main() {
  group('ParallaxMath', () {
    test('Ken Burns: 40 s hin, 40 s zurück, ease-in-out', () {
      expect(ParallaxMath.kenBurns(0), 0);
      expect(ParallaxMath.kenBurns(20000), closeTo(0.5, 1e-9));
      expect(ParallaxMath.kenBurns(40000), closeTo(1, 1e-9));
      expect(ParallaxMath.kenBurns(60000), closeTo(0.5, 1e-9));
      expect(ParallaxMath.kenBurns(80000), closeTo(0, 1e-9));
      expect(ParallaxMath.kenBurns(10000), lessThan(0.25));
    });

    test('vor dem Shader: nur Ken Burns, Richtung je flip', () {
      final a = ParallaxMath.view(sinceStartMs: 40000, flip: false);
      expect(a.zoom, closeTo(1.06, 1e-9));
      expect(a.pan.dx, closeTo(-0.01, 1e-9));
      expect(a.pan.dy, closeTo(-0.006, 1e-9));
      expect(a.off, Offset.zero);
      final b = ParallaxMath.view(sinceStartMs: 40000, flip: true);
      expect(b.pan.dx, closeTo(0.01, 1e-9));
    });

    test('Schwanken und Extra-Zoom blenden über 3 s ein', () {
      final start = ParallaxMath.view(
        sinceStartMs: 0,
        sinceReadyMs: 0,
        flip: false,
      );
      expect(start.zoom, 1);
      expect(start.off, Offset.zero);
      final half = ParallaxMath.view(
        sinceStartMs: 0,
        sinceReadyMs: 1500,
        flip: false,
      );
      expect(half.zoom, closeTo(1.01, 1e-9));
      final full = ParallaxMath.view(
        sinceStartMs: 0,
        sinceReadyMs: 3250,
        flip: false,
      );
      expect(full.zoom, closeTo(1.02, 1e-9));
      // 13-s-Sinus bei einem Viertel seiner Periode: voller Ausschlag.
      expect(full.off.dx, closeTo(ParallaxMath.sway, 1e-9));
      final later = ParallaxMath.view(
        sinceStartMs: 0,
        sinceReadyMs: 6500,
        flip: false,
      );
      expect(later.off.dx, closeTo(0, 1e-9));
    });

    test('Box-uv → Bild-uv mit BoxFit.cover', () {
      final same = ParallaxMath.transform(
        const Size(800, 450),
        const Size(800, 450),
        1,
        Offset.zero,
      );
      expect(same.$1, closeTo(1, 1e-9));
      expect(same.$2, closeTo(1, 1e-9));
      expect(same.$3, closeTo(0, 1e-9));
      expect(same.$4, closeTo(0, 1e-9));
      // Quadrat in 16:9: oben und unten abgeschnitten, Mitte bleibt Mitte.
      final (sx, sy, ox, oy) = ParallaxMath.transform(
        const Size(800, 450),
        const Size(800, 800),
        1,
        Offset.zero,
      );
      expect(sx, closeTo(1, 1e-9));
      expect(sy, closeTo(450 / 800, 1e-9));
      expect(0.5 * sx + ox, closeTo(0.5, 1e-9));
      expect(0.5 * sy + oy, closeTo(0.5, 1e-9));
      // Zoom 2 um die Mitte: die Box zeigt die mittlere Hälfte.
      final z = ParallaxMath.transform(
        const Size(800, 450),
        const Size(800, 450),
        2,
        Offset.zero,
      );
      expect(0 * z.$1 + z.$3, closeTo(0.25, 1e-9));
      expect(1 * z.$1 + z.$3, closeTo(0.75, 1e-9));
    });
  });

  late Client client;
  late Room room;

  setUpAll(() async {
    client = await presentationTestClient('stage_parallax_test');
  });
  setUp(() => room = presentationRoom(client));
  tearDown(() {
    StageParallax.debugProgramLoader = null;
    StageParallax.debugBytesLoader = null;
  });

  Event image(String id) => ev(room, bot, {
    'msgtype': MessageTypes.Image,
    'body': 'bild.png',
    'url': 'mxc://x/$id',
  }, id: id);

  StageState scene({
    String id = r'$s1',
    bool depth = true,
    bool still = false,
    StageMap? map,
  }) => StageState(
    kind: StageKind.picture,
    pictureEvent: image(id),
    sceneEventId: id,
    changeEventId: id,
    sceneChanged: true,
    depth: depth ? _media('depth') : null,
    still: still,
    map: map,
  );

  Future<void> open(
    WidgetTester tester,
    FakeStage c, {
    bool reduced = false,
  }) async {
    await tester.pumpWidget(_stage(c, reduced: reduced));
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('Parallaxe', () {
    testWidgets('ohne Tiefe: Bild mit Ken Burns der Bühne', (tester) async {
      final c = FakeStage(room)..stage = scene(depth: false);
      await open(tester, c);
      expect(find.byKey(StageParallax.layerKey), findsNothing);
      expect(find.byKey(const ValueKey(r'pic-$s1')), findsOneWidget);
      expect(find.byKey(PresentationStage.kenBurnsKey), findsOneWidget);
    });

    testWidgets('still: keine Parallaxe', (tester) async {
      final c = FakeStage(room)..stage = scene(still: true);
      await open(tester, c);
      expect(find.byKey(StageParallax.layerKey), findsNothing);
      expect(find.byKey(const ValueKey(r'pic-$s1')), findsOneWidget);
    });

    testWidgets('Bewegung reduzieren: keine Parallaxe', (tester) async {
      final c = FakeStage(room)..stage = scene();
      await open(tester, c, reduced: true);
      expect(find.byKey(StageParallax.layerKey), findsNothing);
      expect(find.byKey(const ValueKey(r'pic-$s1')), findsOneWidget);
    });

    testWidgets('lädt noch: Bild steht, Ken Burns der Bühne aus', (
      tester,
    ) async {
      final never = Completer<ui.FragmentProgram>();
      StageParallax.debugProgramLoader = () => never.future;
      final c = FakeStage(room)..stage = scene();
      await open(tester, c);
      expect(find.byKey(StageParallax.layerKey), findsOneWidget);
      expect(find.byKey(const ValueKey(r'pic-$s1')), findsOneWidget);
      expect(find.byKey(StageParallax.shaderKey), findsNothing);
      expect(find.byKey(PresentationStage.kenBurnsKey), findsNothing);
      // Das Bild driftet trotzdem (eigener Ken Burns).
      Matrix4 scaleOf() => tester
          .widget<Transform>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey(r'pic-$s1')),
                  matching: find.byType(Transform),
                )
                .first,
          )
          .transform;
      final before = scaleOf().getMaxScaleOnAxis();
      await tester.pump(const Duration(seconds: 20));
      expect(scaleOf().getMaxScaleOnAxis(), greaterThan(before));
    });

    testWidgets('Shader lädt nicht: das flache Bild bleibt', (tester) async {
      StageParallax.debugProgramLoader = () =>
          Future.error(UnsupportedError('kein Shader'));
      StageParallax.debugBytesLoader = (_) async =>
          (Uint8List(0), Uint8List(0));
      final c = FakeStage(room)..stage = scene();
      await open(tester, c);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(StageParallax.layerKey), findsOneWidget);
      expect(find.byKey(const ValueKey(r'pic-$s1')), findsOneWidget);
      expect(find.byKey(StageParallax.shaderKey), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Karte', () {
    StageMap map(String name) => StageMap(name: name, image: _media(name));

    testWidgets('blendet mit dem Szenenwechsel ein', (tester) async {
      final c = FakeStage(room)
        ..stage = scene(id: r'$a', depth: false, map: map('alt'));
      await open(tester, c);
      double opacity() => tester
          .widget<Opacity>(find.byKey(const ValueKey('stage-over-weather')))
          .opacity;
      expect(opacity(), 1);
      c.live(scene(id: r'$b', depth: false, map: map('neu')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(opacity(), closeTo(0.5, 0.05));
      // Die alte Karte blendet gleichzeitig aus, statt sofort zu fehlen.
      final oldMap = find.byKey(const ValueKey(r'stage-over-weather-$a'));
      expect(tester.widget<Opacity>(oldMap).opacity, closeTo(0.5, 0.05));
      expect(
        find.descendant(
          of: oldMap,
          matching: find.byKey(const ValueKey('stage-map-layer')),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(opacity(), 1);
      expect(oldMap, findsNothing);
    });

    testWidgets('Textszene: Text als Band, Karte bleibt sichtbar', (
      tester,
    ) async {
      final c = FakeStage(room)
        ..stage = StageState(
          kind: StageKind.text,
          sceneEventId: r'$t',
          changeEventId: r'$t',
          title: 'Bree',
          text: 'Regen über dem Pony.',
          map: map('karte'),
        );
      await open(tester, c);
      expect(find.byKey(StageCaption.bandKey), findsOneWidget);
      expect(find.text('Regen über dem Pony.'), findsOneWidget);
      expect(find.byKey(StageMapView.bigKey).hitTestable(), findsOneWidget);
      // Ohne Karte deckt der Text die Bühne, mit Karte nur ein Band.
      final band = tester.getRect(find.byKey(StageCaption.bandKey));
      expect(band.height, lessThanOrEqualTo(450 * StageCaption.bandShare));
    });

    testWidgets('langer Text: Band bleibt klein, Text wird kleiner', (
      tester,
    ) async {
      final long = List.filled(60, 'Regen über dem Pony.').join(' ');
      final c = FakeStage(room)
        ..stage = StageState(
          kind: StageKind.text,
          sceneEventId: r'$t',
          changeEventId: r'$t',
          text: long,
          map: map('karte'),
        );
      await open(tester, c);
      final band = tester.getRect(find.byKey(StageCaption.bandKey));
      expect(band.height, lessThanOrEqualTo(450 * StageCaption.bandShare));
      final text = tester.widget<Text>(find.text(long));
      expect(text.maxLines, isNull);
      expect(find.byType(FittedBox), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
