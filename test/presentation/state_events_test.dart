// Spezifikation §12: Bühne und „Angebot weg“ kommen als State-Events
// (state_key "") vom Bridge-Bot.
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/suggestions/suggestions.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

void main() {
  late Client client;
  late Room room;
  late PresentationMarker marker;

  setUpAll(() async {
    client = await presentationTestClient('state_events_test');
  });
  setUp(() {
    room = presentationRoom(client);
    marker = PresentationMarker.of(room)!;
  });

  Event scene(String id, {Map<String, Object?> block = const {}}) =>
      ev(room, bot, {
        'msgtype': MessageTypes.Image,
        'body': 'bild.png',
        'url': 'mxc://x/$id',
        PresentationKeys.scene: block,
      }, id: id);

  Event stage(Map<String, Object?> content, {String sender = bot}) =>
      ev(room, sender, content, type: PresentationTypes.stage, stateKey: '');

  group('Bühne als State-Event', () {
    test('wird im Verlauf gefaltet wie bisher', () {
      final s1 = scene('\$s1');
      final weather = stage({'keep': true, 'weather': 'rain'});
      final s = StageState.foldAll([s1, weather], marker);
      expect(s.sceneEventId, '\$s1');
      expect(s.weather, 'rain');
      expect(s.changeEventId, weather.eventId);
    });

    test('nur im Raum-State: gilt', () {
      final state = stage({'clear': true});
      final s = StageState.foldWithState(const [], state, marker);
      expect(s.changeEventId, state.eventId);
      expect(s.kind, StageKind.empty);
    });

    test('im Raum-State, älter als die letzte Szene: Szene gewinnt, '
        'Wetter bleibt', () {
      final state = stage({'keep': true, 'weather': 'snow'});
      final s1 = scene('\$s1');
      final s = StageState.foldWithState([s1], state, marker);
      expect(s.sceneEventId, '\$s1');
      expect(s.changeEventId, '\$s1');
      expect(s.weather, 'snow');
    });

    test('im Raum-State, neuer als die letzte Szene: gilt', () {
      final s1 = scene('\$s1');
      final state = stage({'clear': true});
      final s = StageState.foldWithState([s1], state, marker);
      expect(s.changeEventId, state.eventId);
      expect(s.kind, StageKind.empty);
    });

    test('steht schon im Verlauf: nicht doppelt', () {
      final s1 = scene('\$s1');
      final state = stage({'keep': true, 'effect': 'shake'});
      final s2 = scene('\$s2');
      final s = StageState.foldWithState([s1, state, s2], state, marker);
      expect(s.changeEventId, '\$s2');
      expect(s.effect, isNull);
    });

    test('von einem Fremden: nicht geglaubt', () {
      final s1 = scene('\$s1');
      final state = stage({'clear': true}, sender: '@fremd:x');
      final s = StageState.foldWithState([s1], state, marker);
      expect(s.changeEventId, '\$s1');
      expect(StageState.foldAll([state], marker).isSet, isFalse);
    });

    test('vom Ghost (ghost_prefix): geglaubt', () {
      final state = stage({'clear': true}, sender: gm);
      expect(
        StageState.foldWithState(const [], state, marker).changeEventId,
        state.eventId,
      );
    });

    test('ist versteckt', () {
      expect(isHiddenPresentationType(PresentationTypes.stage), isTrue);
    });
  });

  group('Angebot weg als State-Event', () {
    Event offer() => ev(room, bot, {
      'msgtype': MessageTypes.Notice,
      'body': 'Was tut ihr?\n1. Warten',
      PresentationKeys.suggestions: {
        'id': '17',
        'entries': [
          {
            'for': null,
            'ask': 'Was tut ihr?',
            'options': ['Warten', 'Zurück'],
          },
        ],
      },
    });

    Event gone({String sender = bot}) => ev(
      room,
      sender,
      {
        PresentationKeys.suggestions: {'id': '17', 'entries': <Object>[]},
      },
      type: PresentationTypes.suggestions,
      stateKey: '',
    );

    test('nimmt das Angebot weg', () {
      final o = offer();
      final found = openSuggestions(
        [gone(), o],
        myUserId: '@me:x',
        trusted: marker.trusts,
      );
      expect(found, isNull);
    });

    test('ohne das State-Event ist das Angebot offen', () {
      final found = openSuggestions(
        [offer()],
        myUserId: '@me:x',
        trusted: marker.trusts,
      );
      expect(found?.open, hasLength(1));
    });

    test('von einem Fremden: Angebot bleibt', () {
      final o = offer();
      final found = openSuggestions(
        [gone(sender: '@fremd:x'), o],
        myUserId: '@me:x',
        trusted: marker.trusts,
      );
      expect(found?.open, hasLength(1));
    });
  });
}
