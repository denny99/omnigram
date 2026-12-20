import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/suggestions/suggestion_chips.dart';
import 'package:fluffychat/suggestions/suggestions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../presentation/presentation_test_utils.dart';

void main() {
  late Client client;
  late Room room;
  setUpAll(() async {
    client = await presentationTestClient('sugg_test');
    room = Room(id: RoomId('!s:x'), client: client);
  });

  const me = '@me:x';

  Event offer(List<Map<String, Object?>> entries, {String sender = '@bot:x'}) =>
      ev(room, sender, {
        'msgtype': 'm.text',
        'body': 'Was tut ihr?\n1. A',
        PresentationKeys.suggestions: {'id': '17', 'entries': entries},
      });
  Event reply(String sender, int entry, {String id = '17'}) => ev(
    room,
    sender,
    {
      'msgtype': 'm.text',
      'body': 'A',
      PresentationKeys.suggestionReply: {'id': id, 'entry': entry, 'option': 1},
    },
  );
  Event text(String sender) =>
      ev(room, sender, {'msgtype': 'm.text', 'body': 'frei'});

  final all = {
    'for': null,
    'ask': 'Was tut ihr?',
    'options': ['A', 'B', 'C', 'D', 'E'],
  };
  final mine = {
    'for': me,
    'label': 'Brór',
    'ask': 'Greifst du an?',
    'options': ['Ja', 'Nein'],
  };
  final other = {
    'for': '@marvin:x',
    'options': ['Ja'],
  };

  // newest first
  List<int>? open(List<Event> oldestFirst, {bool Function(String)? trusted}) =>
      openSuggestions(
        oldestFirst.reversed,
        myUserId: me,
        trusted: trusted ?? (s) => s != me,
      )?.open.map((o) => o.index).toList();

  test('Einträge an mich und an alle, nicht an andere; höchstens 4', () {
    final o = offer([all, other, mine]);
    expect(open([o]), [0, 2]);
    expect(SuggestionOffer.ofEvent(o)!.entries[0].options.length, 4);
  });

  test('entries: [] nimmt das Angebot weg', () {
    expect(
      open([
        offer([all]),
        offer([]),
      ]),
      isNull,
    );
  });

  test('Neuestes Angebot zählt', () {
    expect(
      open([
        offer([mine]),
        offer([all]),
      ]),
      [0],
    );
  });

  test('Beantwortet: meine Antwort, bei for: null auch fremde', () {
    expect(
      open([
        offer([all, mine]),
        reply(me, 1),
      ]),
      [0],
    );
    expect(
      open([
        offer([all, mine]),
        reply('@marvin:x', 0),
      ]),
      [1],
    );
    // Fremde Antwort auf meinen Eintrag zählt nicht.
    expect(
      open([
        offer([all, mine]),
        reply('@marvin:x', 1),
      ]),
      [0, 1],
    );
    // Antwort auf ein anderes Angebot zählt nicht.
    expect(
      open([
        offer([mine]),
        reply(me, 0, id: '16'),
      ]),
      [0],
    );
    // Antwort vor dem Angebot zählt nicht.
    expect(
      open([
        reply(me, 0),
        offer([mine]),
      ]),
      [0],
    );
    expect(
      open([
        offer([mine]),
        reply(me, 0),
      ]),
      isNull,
    );
  });

  test('Freie Antwort von mir erledigt alles, fremde nichts', () {
    expect(
      open([
        offer([all, mine]),
        text('@marvin:x'),
      ]),
      [0, 1],
    );
    expect(
      open([
        offer([all, mine]),
        text(me),
      ]),
      isNull,
    );
  });

  test('Nur vertrauenswürdige Absender, nie ich selbst', () {
    expect(
      open([
        offer([all], sender: me),
      ]),
      isNull,
    );
    expect(
      open([
        offer([all], sender: '@marvin:x'),
      ], trusted: (s) => s == gm),
      isNull,
    );
    expect(
      open([
        offer([all], sender: gm),
      ], trusted: (s) => s == gm),
      [0],
    );
  });

  test('Präsentationsraum: nur der Spielleitung wird geglaubt', () {
    final p = presentationRoom(client);
    final trust = suggestionTrust(p);
    expect(trust(gm), isTrue);
    expect(trust('@marvin:x'), isFalse);
    final plain = suggestionTrust(room);
    expect(plain('@marvin:x'), isTrue);
    expect(plain(me), isFalse);
  });

  test(
    'Eigenständiges Event: Block als ganzer Inhalt oder unter Schlüssel',
    () {
      final whole = ev(room, '@bot:x', {
        'id': '18',
        'entries': [all],
      }, type: PresentationTypes.suggestions);
      expect(SuggestionOffer.ofEvent(whole)!.id, '18');
      expect(open([whole]), [0]);
      final nested = ev(room, '@bot:x', {
        PresentationKeys.suggestions: {
          'id': '19',
          'entries': [mine],
        },
      }, type: PresentationTypes.suggestions);
      expect(SuggestionOffer.ofEvent(nested)!.id, '19');
    },
  );

  test('Antwort-Inhalt', () {
    final o = SuggestionOffer.ofEvent(offer([all, mine]))!;
    expect(suggestionReplyContent(o, 1, 0), {
      'msgtype': 'm.text',
      'body': 'Ja',
      PresentationKeys.suggestionReply: {'id': '17', 'entry': 1, 'option': 1},
    });
  });
}
