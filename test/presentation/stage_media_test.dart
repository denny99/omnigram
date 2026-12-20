import 'dart:async';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_clip.dart';
import 'package:fluffychat/presentation/stage_film.dart';
import 'package:fluffychat/presentation/stage_layers.dart';
import 'package:fluffychat/presentation/stage_map.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:video_player/video_player.dart';

import 'presentation_test_utils.dart';

class FakeStage extends PresentationController {
  FakeStage(super.room);

  void push() => notifyListeners();

  /// Ein neuer Stand, der live kommt.
  void live(StageState s) {
    stage = s;
    animateStage = true;
    push();
  }
}

/// Spielt ohne Plattform: setzt nur [value].
class FakeVideo extends VideoPlayerController {
  FakeVideo() : super.networkUrl(Uri.parse('https://x/clip.mp4'));

  double volume = 0;
  bool looping = false;

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      isInitialized: true,
      duration: const Duration(seconds: 4),
      size: const Size(160, 90),
    );
  }

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);

  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);

  @override
  Future<void> setVolume(double volume) async => this.volume = volume;

  @override
  Future<void> setLooping(bool looping) async => this.looping = looping;

  void end() => value = value.copyWith(
    position: value.duration,
    isPlaying: false,
    isCompleted: true,
  );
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

PresentationMedia _media(String name, {int w = 800, int h = 400}) =>
    PresentationMedia({
      'url': 'mxc://x/$name',
      'info': {'w': w, 'h': h},
    });

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await presentationTestClient('stage_media_test');
  });
  setUp(() => room = presentationRoom(client));
  tearDown(() {
    StageClip.debugOpener = null;
    StageClip.debugResetSound();
  });

  Event image(String id) => ev(room, bot, {
    'msgtype': MessageTypes.Image,
    'body': 'bild.png',
    'url': 'mxc://x/$id',
  }, id: id);

  StageState withMap(
    StageMap map, {
    String scene = r'$s1',
    String? change,
    bool keep = false,
  }) => StageState(
    kind: StageKind.picture,
    pictureEvent: image(scene),
    sceneEventId: scene,
    changeEventId: change ?? scene,
    sceneChanged: !keep,
    map: map,
  );

  StageMap map({
    double x = 50,
    double y = 50,
    bool big = false,
    bool placesOff = false,
    List<String> fog = const [],
  }) => StageMap(
    name: 'Bree',
    image: _media('map'),
    markers: [
      MapMarker(name: 'Brór', x: x, y: y),
      const MapMarker(name: 'Gaffer', x: 20, y: 20, npc: true),
    ],
    places: const [MapPlace(name: 'Pony', x: 70, y: 30)],
    placesOff: placesOff,
    fog: fog,
    big: big,
  );

  Future<void> open(
    WidgetTester tester,
    FakeStage c, {
    bool reduced = false,
  }) async {
    await tester.pumpWidget(_stage(c, reduced: reduced));
    await tester.pump(const Duration(milliseconds: 100));
  }

  group('Karte', () {
    testWidgets('klein als Kärtchen, Marker an seiner Stelle, Tipp = groß', (
      tester,
    ) async {
      final c = FakeStage(room)..stage = withMap(map(x: 25, y: 50));
      await open(tester, c);
      final card = find.byKey(StageMapView.cardKey);
      expect(card, findsOneWidget);
      expect(find.byKey(StageMapView.bigKey), findsNothing);
      // Das Bild der Szene bleibt dahinter.
      expect(find.byKey(const ValueKey(r'pic-$s1')), findsOneWidget);
      final box = tester.getRect(card);
      // Kärtchen unten rechts, im Seitenverhältnis 2:1.
      expect(box.right, greaterThan(600));
      expect(box.width / box.height, closeTo(2, 0.02));
      final at = tester.getCenter(find.byKey(StageMapView.markerKey('Brór')));
      expect(at.dx, closeTo(box.left + box.width * 0.25, 1));
      expect(at.dy, closeTo(box.center.dy, 1));
      expect(find.byKey(StageMapView.placeKey('Pony')), findsOneWidget);
      expect(find.text('Gaffer'), findsOneWidget);

      await tester.tap(card);
      await tester.pump();
      expect(find.byKey(StageMapView.bigKey), findsOneWidget);
    });

    testWidgets('big füllt die Bühne; places_off blendet Orte aus; Nebel', (
      tester,
    ) async {
      final c = FakeStage(room)
        ..stage = withMap(
          map(big: true, placesOff: true, fog: ['0110', '1111']),
        );
      await open(tester, c);
      expect(find.byKey(StageMapView.bigKey), findsOneWidget);
      expect(find.byKey(StageMapView.cardKey), findsNothing);
      expect(find.byKey(StageMapView.placeKey('Pony')), findsNothing);
      final fog = tester.widget<CustomPaint>(find.byKey(StageMapView.fogKey));
      expect(fog.painter, isA<StageFogPainter>());
    });

    testWidgets('keep: Marker gleiten 0,8 s zur neuen Stelle', (tester) async {
      final c = FakeStage(room)..stage = withMap(map(x: 20));
      await open(tester, c);
      final card = tester.getRect(find.byKey(StageMapView.cardKey));
      double x() =>
          tester.getCenter(find.byKey(StageMapView.markerKey('Brór'))).dx;
      expect(x(), closeTo(card.left + card.width * 0.2, 1));

      c.live(withMap(map(x: 80), change: r'$k1', keep: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final mid = x();
      expect(mid, greaterThan(card.left + card.width * 0.25));
      expect(mid, lessThan(card.left + card.width * 0.75));
      await tester.pump(const Duration(milliseconds: 500));
      expect(x(), closeTo(card.left + card.width * 0.8, 1));
    });

    testWidgets('Bewegung reduzieren: Marker springen', (tester) async {
      final c = FakeStage(room)..stage = withMap(map(x: 20));
      await open(tester, c, reduced: true);
      final card = tester.getRect(find.byKey(StageMapView.cardKey));
      c.live(withMap(map(x: 80), change: r'$k1', keep: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(
        tester.getCenter(find.byKey(StageMapView.markerKey('Brór'))).dx,
        closeTo(card.left + card.width * 0.8, 1),
      );
    });
  });

  group('Clip', () {
    StageState clip({bool after = true, bool loop = false, String? weather}) =>
        StageState(
          weather: weather,
          kind: StageKind.video,
          pictureEvent: ev(room, bot, {
            'msgtype': MessageTypes.Video,
            'body': 'clip.mp4',
            'url': 'mxc://x/clip',
          }, id: r'$v1'),
          sceneEventId: r'$v1',
          changeEventId: r'$v1',
          sceneChanged: true,
          loop: loop,
          after: after ? _media('after') : null,
        );
    const afterPic = ValueKey(r'pic-$v1#mxc://x/after');

    testWidgets('der Platz ersetzt das Bild, solange der Clip lädt', (
      tester,
    ) async {
      final pending = Completer<VideoPlayerController>();
      StageClip.debugOpener = (_) => pending.future;
      final c = FakeStage(room)..stage = StageState.empty;
      await open(tester, c);
      c.live(clip());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(StageClip.posterKey), findsOneWidget);
      expect(find.byKey(const ValueKey(r'pic-$v1')), findsOneWidget);
      // Das Bild danach zeigt die Bühne erst am Ende des Clips.
      expect(find.byKey(afterPic), findsNothing);
      expect(find.byKey(PresentationStage.kenBurnsKey), findsNothing);
    });

    testWidgets('spielt stumm, Ton-Knopf auch bei Wetter; am Ende after', (
      tester,
    ) async {
      final video = FakeVideo();
      StageClip.debugOpener = (_) async => video;
      final c = FakeStage(room)..stage = StageState.empty;
      await open(tester, c);
      c.live(clip(weather: 'rain'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(StageClip.videoKey), findsOneWidget);
      expect(video.value.isPlaying, isTrue);
      expect(video.volume, 0);
      expect(find.byTooltip('Ton an'), findsOneWidget);
      await tester.tap(find.byKey(StageClip.soundKey));
      await tester.pump();
      expect(video.volume, 1);
      expect(find.byTooltip('Ton aus'), findsOneWidget);

      video.end();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(StageClip.afterKey), findsOneWidget);
      expect(find.byKey(StageClip.soundKey), findsNothing);
    });

    testWidgets('loop: spielt weiter, kein Bild danach', (tester) async {
      final video = FakeVideo();
      StageClip.debugOpener = (_) async => video;
      final c = FakeStage(room)..stage = StageState.empty;
      await open(tester, c);
      c.live(clip(loop: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(video.looping, isTrue);
      video.end();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(StageClip.videoKey), findsOneWidget);
      expect(find.byKey(StageClip.afterKey), findsNothing);
    });

    testWidgets('ohne Player: Bild danach, sonst Vorschaubild', (tester) async {
      StageClip.debugOpener = (_) async => throw UnsupportedError('test');
      final c = FakeStage(room)..stage = StageState.empty;
      await open(tester, c);
      c.live(clip());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(StageClip.afterKey), findsOneWidget);
      expect(find.byKey(afterPic), findsOneWidget);

      final c2 = FakeStage(room)..stage = StageState.empty;
      await open(tester, c2);
      c2.live(clip(after: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(StageClip.posterKey), findsOneWidget);
      expect(find.byKey(StageClip.soundKey), findsNothing);
    });

    testWidgets('beim Öffnen mit Bild danach: gleich das Bild', (tester) async {
      var opened = false;
      StageClip.debugOpener = (_) {
        opened = true;
        return Completer<VideoPlayerController>().future;
      };
      final c = FakeStage(room)..stage = clip();
      await open(tester, c);
      expect(find.byKey(afterPic), findsOneWidget);
      expect(opened, isFalse);
    });
  });

  group('Rückblick', () {
    StageState slides({bool recap = true}) => StageState(
      kind: StageKind.slides,
      sceneEventId: r'$r1',
      changeEventId: r'$r1',
      sceneChanged: true,
      recap: recap,
      slides: [
        RecapSlide(image: _media('a'), seconds: 2),
        RecapSlide(image: _media('b'), seconds: 3, title: 'Der Turm'),
      ],
    );

    testWidgets('live: Überschrift, dann Folienwechsel nach seconds', (
      tester,
    ) async {
      final c = FakeStage(room)..stage = StageState.empty;
      await open(tester, c);
      c.live(slides());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(StageSlides.headingKey), findsOneWidget);
      expect(find.text('Was bisher geschah'), findsOneWidget);
      expect(find.byKey(StageSlides.slideKey(0)), findsOneWidget);
      expect(find.byKey(StageSlides.slideKey(1)), findsNothing);

      // Nach 2 s überblendet Folie 2 (1,5 s), dann steht sie allein.
      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.byKey(StageSlides.slideKey(0)), findsOneWidget);
      expect(find.byKey(StageSlides.slideKey(1)), findsOneWidget);
      expect(find.text('Der Turm'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(StageSlides.slideKey(0)), findsNothing);
      expect(find.byKey(StageSlides.slideKey(1)), findsOneWidget);

      // Nach 5,5 s (+ Ausblenden) ist die Überschrift weg; die letzte Folie
      // bleibt.
      await tester.pump(const Duration(seconds: 4));
      expect(find.byKey(StageSlides.headingKey), findsNothing);
      expect(find.byKey(StageSlides.slideKey(1)), findsOneWidget);
    });

    testWidgets('beim Öffnen: letzte Folie, keine Überschrift', (tester) async {
      final c = FakeStage(room)..stage = slides();
      await open(tester, c);
      expect(find.byKey(StageSlides.slideKey(1)), findsOneWidget);
      expect(find.byKey(StageSlides.slideKey(0)), findsNothing);
      expect(find.byKey(StageSlides.headingKey), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(find.byKey(StageSlides.slideKey(1)), findsOneWidget);
    });
  });

  group('Abspann', () {
    StageState credits(String change) => StageState(
      kind: StageKind.picture,
      pictureEvent: image(r'$s1'),
      sceneEventId: r'$s1',
      changeEventId: change,
      credits: const Credits(
        title: 'Die Brücke von Archet',
        heroes: ['Brór', 'Lin'],
        npcs: ['Gaffer'],
        places: ['Bree'],
        lines: ['Ende'],
      ),
    );

    double rollTop(WidgetTester tester) =>
        tester.getTopLeft(find.byKey(StageCredits.rollKey)).dy;

    testWidgets('live: rollt mit 36 px/s herauf', (tester) async {
      final c = FakeStage(room)..stage = withMap(map());
      await open(tester, c);
      expect(find.byKey(StageCredits.rollKey), findsNothing);
      c.live(credits(r'$c1'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Die Helden'), findsOneWidget);
      expect(find.text('Begegnungen'), findsOneWidget);
      expect(find.text('Schauplätze'), findsOneWidget);
      final start = rollTop(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(start - rollTop(tester), closeTo(72, 6));
    });

    testWidgets('beim Öffnen: steht am Ende, rollt nicht', (tester) async {
      final c = FakeStage(room)..stage = credits(r'$c1');
      await open(tester, c);
      await tester.pump(const Duration(milliseconds: 100));
      final end = rollTop(tester);
      // Ganz durchgelaufen: der Anfang steht über der Bühnenmitte.
      expect(
        end,
        lessThan(tester.getCenter(find.byType(PresentationStage)).dy),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(rollTop(tester), end);
    });
  });
}
