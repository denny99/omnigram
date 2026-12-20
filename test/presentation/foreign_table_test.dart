import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

const relay = '@signal_denny:y';
const player = '@signal_yannick:y';

const offerText =
    'Was tut ihr?\n1. Die Tür aufbrechen\n2. Leise lauschen\n(Zahl oder eigene Worte)';

Map<String, Object?> text(String body, {String? html}) => {
  'msgtype': MessageTypes.Text,
  'body': body,
  if (html != null) ...{
    'format': 'org.matrix.custom.html',
    'formatted_body': html,
  },
};

Map<String, Object?> voice({String? body, String? filename = 'SL.ogg'}) => {
  'msgtype': MessageTypes.Audio,
  'body': body ?? filename ?? 'audio',
  'filename': ?filename,
  'info': {'mimetype': 'audio/ogg'},
  'org.matrix.msc3245.voice': <String, Object?>{},
  'url': 'mxc://x/v',
};

Map<String, Object?> image(String body) => {
  'msgtype': MessageTypes.Image,
  'body': body,
  'filename': 'scene.png',
  'url': 'mxc://x/i',
};

void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await presentationTestClient('foreign_table');
  });

  setUp(() {
    room = Room(
      id: RoomId('!r${DateTime.now().microsecondsSinceEpoch}:x'),
      client: client,
    );
  });

  /// Beide Absender-Varianten: [sl] ist Absender, [p] das Präfix im Text.
  for (final (name, sl, p) in [('Ghost', gm, ''), ('Relay', relay, 'SL: ')]) {
    group(name, () {
      test('Angebot wird zu Frage und Optionen', () {
        final e = ev(room, sl, text('$p$offerText'));
        final offer = ForeignTable.offerOf(e)!;
        expect(offer.question, 'Was tut ihr?');
        expect(offer.options, ['Die Tür aufbrechen', 'Leise lauschen']);
        expect(ForeignTable.looksLikeTable([e]), isTrue);
      });

      test('kein Angebot ohne Schlusszeile oder mit Lücke', () {
        expect(
          ForeignTable.offerOf(ev(room, sl, text('${p}Ihr steht im Regen.'))),
          isNull,
        );
        expect(
          ForeignTable.offerOf(
            ev(
              room,
              sl,
              text('${p}Was?\n1. A\n3. B\n(Zahl oder eigene Worte)'),
            ),
          ),
          isNull,
        );
        expect(
          ForeignTable.offerOf(ev(room, sl, text('${p}Was?\n1. A\n2. B'))),
          isNull,
        );
      });

      test('Bild mit Titel', () {
        final e = ev(room, sl, image('${p}Das Haus am Moor'));
        expect(ForeignTable.sceneTitleOf(e), 'Das Haus am Moor');
        final scene = ForeignTable.latestScene([
          ev(room, sl, text('${p}x')),
          e,
        ]);
        expect(scene?.title, 'Das Haus am Moor');
        expect(scene?.event.eventId, e.eventId);
      });

      test('Text und Stimme direkt danach sind ein Paar', () {
        final t = ev(room, sl, text('${p}Es knarrt.'));
        final v = ev(room, sl, voice(body: p.isEmpty ? null : 'SL'));
        final events = [v, t];
        expect(ForeignTable.voiceFor(t, events)?.eventId, v.eventId);
        expect(ForeignTable.isPairedVoice(v, events), isTrue);
        expect(ForeignTable.looksLikeTable(events), isTrue);
      });

      test('eine Nachricht dazwischen: kein Paar', () {
        final t = ev(room, sl, text('${p}Es knarrt.'));
        final x = ev(room, player, text('Hä?'));
        final v = ev(room, sl, voice());
        final events = [v, x, t];
        expect(ForeignTable.voiceFor(t, events), isNull);
        expect(ForeignTable.isPairedVoice(v, events), isFalse);
      });

      test('Präfix weg, Absätze und NPC als Abschnitte', () {
        final e = ev(
          room,
          sl,
          text(
            '${p}Der Wind heult.\n\n**Marta**: „Geht weg!“',
            html:
                '${p.isEmpty ? '' : '<b>SL</b>: '}Der Wind heult.<br><br><strong>Marta</strong>: „Geht weg!“',
          ),
        );
        final body = ForeignTable.textOf(e)!;
        expect(body.startsWith('SL'), isFalse);
        final parts = ForeignTable.partsOf(body);
        expect(parts.length, 2);
        expect(parts[0].isNarrator, isTrue);
        expect(parts[0].text, 'Der Wind heult.');
        expect(parts[1].who, 'Marta');
        expect(parts[1].text, '„Geht weg!“');
        final clean = ForeignTable.withoutPrefix(e);
        expect(clean.body.startsWith('SL: '), isFalse);
        expect(clean.content['formatted_body'], startsWith('Der Wind heult.'));
      });

      test('Angebot offen bis zur Antwort oder neuen Antwort der SL', () {
        final o = ev(room, sl, text('$p$offerText'));
        expect(ForeignTable.openOffer([o])?.offer.options.length, 2);
        expect(
          ForeignTable.openOffer([ev(room, player, text('1')), o]),
          isNull,
        );
        expect(
          ForeignTable.openOffer([ev(room, sl, text('${p}Weiter.')), o]),
          isNull,
        );
        // Ein Szenenbild der SL danach lässt es offen.
        expect(
          ForeignTable.openOffer([ev(room, sl, image('${p}Moor')), o]),
          isNotNull,
        );
      });
    });
  }

  test('gewöhnlicher Chat ist kein Spieltisch', () {
    final events = [
      ev(room, player, text('SL: hallo')),
      ev(room, relay, text('Hi')),
      ev(room, player, image('urlaub.jpg')),
    ];
    expect(ForeignTable.looksLikeTable(events), isFalse);
    expect(ForeignTable.textOf(events[1]), isNull);
    expect(ForeignTable.sceneTitleOf(events[2]), isNull);
  });

  test(
    'Präfix und Mensch hinter demselben Puppet sind verschiedene Sprecher',
    () {
      final a = ev(room, relay, text('SL: Es regnet.'));
      final b = ev(room, relay, text('Ich gehe rein.'));
      expect(ForeignTable.sameSpeaker(a, b), isFalse);
      expect(
        ForeignTable.sameSpeaker(a, ev(room, relay, text('SL: Und?'))),
        isTrue,
      );
    },
  );

  test('Bild mit dem Standardformat des Relays', () {
    final e = ev(room, relay, image('SL sent an image: Die Kapelle'));
    expect(ForeignTable.sceneTitleOf(e), 'Die Kapelle');
    expect(ForeignTable.withoutPrefix(e).body, 'Die Kapelle');
    expect(ForeignTable.looksLikeTable([e]), isTrue);
    expect(
      ForeignTable.sceneTitleOf(ev(room, relay, image('SL sent an image'))),
      '',
    );
  });

  test('unbeschriftete Stimme nach dem Angebot lässt es offen', () {
    final o = ev(room, relay, text('SL: $offerText'));
    final own = ev(room, relay, voice(filename: null, body: 'audio'));
    expect(ForeignTable.openOffer([own, o]), isNotNull);
    final other = ev(room, player, voice(filename: null, body: 'audio'));
    expect(ForeignTable.openOffer([other, o]), isNull);
  });
}
