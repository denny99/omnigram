import 'package:fluffychat/networks/bridge_alert_push_rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Client extends Client {
  _Client(super.name, {required super.database});

  @override
  UserId? get userID => UserId('@denny:family-price.de');
}

void main() {
  const roomId = '!bot:family-price.de';
  late Room room;

  setUpAll(() async {
    final client = _Client(
      'x',
      database: await MatrixSdkDatabase.init(
        'x',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    room = Room(id: RoomId(roomId), client: client);
  });

  final alert = PushRule(
    ruleId: bridgeAlertRuleId,
    default$: false,
    enabled: true,
    actions: bridgeAlertActions,
    conditions: bridgeAlertConditions('family-price.de'),
  );
  final mute = PushRule(
    ruleId: roomId,
    default$: false,
    enabled: true,
    actions: const [],
    conditions: [
      PushCondition(kind: 'event_match', key: 'room_id', pattern: roomId),
    ],
  );
  final master = PushRule(
    ruleId: '.m.rule.master',
    default$: true,
    enabled: false,
    actions: const [],
  );

  Event message(String sender, {String? state}) => Event(
    type: EventTypes.Message,
    content: {
      'msgtype': 'm.text',
      'body': 'Logged out from Google account',
      if (state != null) 'fi.mau.bridge_state': {'state_event': state},
    },
    senderId: UserId(sender),
    eventId: EventId('\$e'),
    originServerTs: DateTime(2026),
    room: room,
  );

  EvaluatedPushRuleAction match(List<PushRule> rules, Event event) =>
      PushruleEvaluator.fromRuleset(PushRuleSet(override: rules)).match(event);

  const bot = '@googlechatbot:family-price.de';

  test('Abmeldung meldet sich trotz stummem Bot-Chat', () {
    final result = match([alert, mute], message(bot, state: 'BAD_CREDENTIALS'));
    expect(result.notify, isTrue);
    expect(result.highlight, isTrue);
  });

  test('Antworten des Bots und andere Zustände bleiben stumm', () {
    expect(match([alert, mute], message(bot)).notify, isFalse);
    expect(
      match([alert, mute], message(bot, state: 'CONNECTED')).notify,
      isFalse,
    );
  });

  test('Nur Bots des eigenen Servers', () {
    for (final sender in ['@marvin:family-price.de', '@xbot:example.org']) {
      expect(
        match([alert, mute], message(sender, state: 'BAD_CREDENTIALS')).notify,
        isFalse,
        reason: sender,
      );
    }
  });

  group('bridgeAlertPlacement', () {
    test('steht oben: nichts zu tun', () {
      expect(
        bridgeAlertPlacement(PushRuleSet(override: [master, alert, mute])),
        (ok: true, before: null),
      );
    });

    test('unter einer späteren Stummschaltung: davor einreihen', () {
      expect(
        bridgeAlertPlacement(PushRuleSet(override: [master, mute, alert])),
        (ok: false, before: roomId),
      );
    });

    test('fehlt sie, auch ohne eigene Regeln', () {
      expect(bridgeAlertPlacement(PushRuleSet(override: [master])), (
        ok: false,
        before: null,
      ));
      expect(bridgeAlertPlacement(null), (ok: false, before: null));
    });
  });
}
