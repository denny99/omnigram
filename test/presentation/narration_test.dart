import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/narration_bubble.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_host.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_voice.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

class FakeStage extends PresentationController {
  FakeStage(super.room);

  void push() => notifyListeners();
}

/// Merkt sich, was abgespielt werden sollte.
class FakeVoice implements StageVoice {
  final played = <String>[];
  int stops = 0;

  @override
  Future<void> play(Event event) async => played.add(event.eventId);

  @override
  Future<void> stop() async => stops++;

  @override
  void dispose() {}
}

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('de'),
  localizationsDelegates: L10n.localizationsDelegates,
  supportedLocales: L10n.supportedLocales,
  home: Scaffold(body: child),
);

Widget _picture(BuildContext context, Event e) => const SizedBox.expand();

const _block = {
  'who': '',
  'seconds': 6.0,
  'parts': [
    {'who': '', 'text': 'Die Tür knarrt.', 'avatar': null, 'seconds': 2.0},
    {'who': 'Horst', 'text': 'Wer da?', 'avatar': null, 'seconds': 2.0},
    {'who': '', 'text': 'Stille.', 'avatar': null, 'seconds': 2.0},
  ],
};

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await presentationTestClient('narration_test');
  });
  setUp(() => room = presentationRoom(client));

  Event answer({bool audio = false, String sender = gm}) => ev(room, sender, {
    'msgtype': audio ? MessageTypes.Audio : MessageTypes.Text,
    'body': 'Die Tür knarrt.\n\nHorst: „Wer da?“\n\nStille.',
    if (audio) ...{
      'filename': 'antwort.wav',
      'url': 'mxc://x/antwort',
      'info': {'mimetype': 'audio/wav', 'duration': 6000},
      'format': 'org.matrix.custom.html',
      'formatted_body':
          'Die Tür knarrt.<br><br><strong>Horst</strong>: „Wer da?“',
    },
    PresentationKeys.line: _block,
  });

  NarrationBubble bubble(Event e, {Widget Function(Event)? player}) =>
      NarrationBubble(
        event: e,
        parts: NarrationBubble.partsOf(e)!,
        textColor: Colors.black,
        linkColor: Colors.blue,
        player: player,
      );

  test('Abschnitte nur von der Spielleitung eines Präsentationsraums', () {
    expect(NarrationBubble.partsOf(answer())?.length, 3);
    expect(NarrationBubble.partsOf(answer(sender: '@fremd:x')), isNull);
    final plain = ev(room, gm, {'msgtype': MessageTypes.Text, 'body': 'x'});
    expect(NarrationBubble.partsOf(plain), isNull);
  });

  testWidgets('Blase: Abschnitte, Name nur beim NPC', (tester) async {
    await tester.pumpWidget(_app(bubble(answer())));
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 3; i++) {
      expect(find.byKey(NarrationBubble.sectionKey(i)), findsOneWidget);
    }
    expect(find.byKey(NarrationBubble.sectionKey(3)), findsNothing);
    expect(find.byKey(NarrationBubble.speakerKey), findsOneWidget);
    expect(find.text('Horst'), findsOneWidget);
    expect(find.text('H'), findsOneWidget); // ohne Porträt der Anfangsbuchstabe
    expect(find.text('Wer da?'), findsOneWidget);
    expect(find.text('Die Tür knarrt.'), findsOneWidget);
  });

  testWidgets('Blase mit Stimme: Text und Abspieler ohne Bildunterschrift', (
    tester,
  ) async {
    Event? given;
    await tester.pumpWidget(
      _app(
        bubble(
          answer(audio: true),
          player: (e) {
            given = e;
            return const Icon(Icons.play_arrow, key: ValueKey('player'));
          },
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('player')), findsOneWidget);
    expect(find.text('Stille.'), findsOneWidget);
    expect(given?.body, 'antwort.wav');
    expect(given?.messageType, MessageTypes.Audio);
    // Keine Bildunterschrift im Abspieler: auch der formatierte Text ist weg.
    expect(given?.content['formatted_body'], isNull);
    expect(given?.fileDescription, isNull);
  });

  PresentationMoment<NarrationLine> moment(Event e, {required bool live}) =>
      PresentationMoment(
        NarrationLine(LineBlock.ofContent(e.content), e.body),
        e,
        DateTime.now(),
        live,
      );

  Future<FakeVoice> open(WidgetTester tester, FakeStage c) async {
    final voice = FakeVoice();
    final input = TextEditingController();
    addTearDown(input.dispose);
    await tester.pumpWidget(
      _app(
        PresentationFullscreen(
          controller: c,
          input: input,
          onSend: () async {},
          events: () => const <Event>[],
          pictureBuilder: _picture,
          voice: () => voice,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    return voice;
  }

  testWidgets('Vollbild: Untertitel gehen die Abschnitte durch', (
    tester,
  ) async {
    final c = FakeStage(room)..stage = const StageState();
    final voice = await open(tester, c);
    c.line = moment(answer(), live: true);
    c.push();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Die Tür knarrt.'), findsOneWidget);
    expect(find.text('Horst'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Wer da?'), findsOneWidget);
    expect(find.text('Horst'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Stille.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Stille.'), findsNothing);
    expect(voice.played, isEmpty, reason: 'ohne Ton nichts abzuspielen');
  });

  testWidgets('Vollbild: Stimme spielt nur live, nicht beim Öffnen', (
    tester,
  ) async {
    PresentationFullscreen.muted.value = false;
    final first = answer(audio: true);
    final c = FakeStage(room)
      ..stage = const StageState()
      ..line = moment(first, live: true);
    final voice = await open(tester, c);
    expect(voice.played, isEmpty, reason: 'stand schon beim Öffnen');

    final old = answer(audio: true);
    c.line = moment(old, live: false); // aus dem Verlauf
    c.push();
    await tester.pump(const Duration(milliseconds: 100));
    expect(voice.played, isEmpty);

    final fresh = answer(audio: true);
    c.line = moment(fresh, live: true);
    c.push();
    await tester.pump(const Duration(milliseconds: 100));
    c.push(); // derselbe Stand noch einmal: nicht noch einmal
    await tester.pump(const Duration(milliseconds: 100));
    expect(voice.played, [fresh.eventId]);

    // stumm: hält an, das nächste spielt nicht
    await tester.tap(find.byKey(PresentationFullscreen.muteKey));
    await tester.pump(const Duration(milliseconds: 100));
    expect(voice.stops, greaterThan(0));
    c.line = moment(answer(audio: true), live: true);
    c.push();
    await tester.pump(const Duration(milliseconds: 100));
    expect(voice.played, [fresh.eventId]);
    PresentationFullscreen.muted.value = false;
    await tester.pump(const Duration(seconds: 8));
  });
}
