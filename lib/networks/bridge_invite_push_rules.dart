import 'package:matrix/matrix.dart';

/// Einladungen von Bridges (Bot und Ghosts) lösen keine Mitteilung aus: Das
/// Double-Puppet nimmt sie sowieso an, „Mail bridge bot möchte chatten“ ist
/// für nichts gut. Als Push-Regel auf dem Server, damit es für alle Geräte gilt
/// und gar kein Push verschickt wird.
///
/// Absender: `@…bot:…` (whatsappbot, emailbot, …) und die Ghosts der Netze.
const bridgeInviteSenderPatterns = <String, String>{
  'bot': '@*bot:*',
  'whatsapp': '@whatsapp_*',
  'signal': '@signal_*',
  'telegram': '@telegram_*',
  'discord': '@discord_*',
  'googlechat': '@googlechat_*',
  'steam': '@steam_*',
  'email': '@email_*',
  'teamspeak': '@teamspeak_*',
  'zuhause': '@zuhause_*',
  'dndstudio': '@dndstudio_*',
  'claudecode': '@claudecode_*',
};

const _rulePrefix = 'de.deltastone.bridge_invite.';

String bridgeInviteRuleId(String key) => '$_rulePrefix$key';

/// Ob [ruleId] eine der Regeln oben ist.
bool isBridgeInviteRuleId(String ruleId) => ruleId.startsWith(_rulePrefix);

/// Die Bedingungen einer Regel: Einladung an [userId] von [senderPattern].
List<PushCondition> bridgeInviteConditions(
  String userId,
  String senderPattern,
) => [
  PushCondition(kind: 'event_match', key: 'type', pattern: 'm.room.member'),
  PushCondition(
    kind: 'event_match',
    key: 'content.membership',
    pattern: 'invite',
  ),
  PushCondition(kind: 'event_match', key: 'state_key', pattern: userId),
  PushCondition(kind: 'event_match', key: 'sender', pattern: senderPattern),
];

/// Legt fehlende Regeln an; vorhandene bleiben unberührt. Fehler nur ins Log.
Future<void> ensureBridgeInvitePushRules(Client client) async {
  final userId = client.userID;
  if (userId == null) return;
  final existing = {
    for (final rule in client.globalPushRules?.override ?? const <PushRule>[])
      rule.ruleId,
  };
  for (final entry in bridgeInviteSenderPatterns.entries) {
    final id = bridgeInviteRuleId(entry.key);
    if (existing.contains(id)) continue;
    try {
      await client.setPushRule(
        PushRuleKind.override,
        id,
        const [],
        conditions: bridgeInviteConditions(userId, entry.value),
      );
    } catch (e) {
      Logs().w('Push-Regel $id nicht angelegt', e);
    }
  }
}

/// Messenger: Ein Raum ohne sichtbare Nachricht und ohne eigene
/// Lesebestätigung zählt auf dem Server oft noch die Einladung des
/// Bridge-Bots (vor den Regeln oben auch mit Mitteilung). Die App sieht dort 0,
/// Synapse schickt sie aber mit jedem Push als Zahl ans iPhone-Symbol, und ohne
/// Nachricht setzt die App nie eine Lesebestätigung. Deshalb einmal je Start
/// bis zum letzten Ereignis des Raums als gelesen markieren.
Future<void> clearInviteOnlyNotifications(Client client) async {
  final rooms = client.rooms.where(
    (r) =>
        r.membership == Membership.join &&
        r.lastEvent == null &&
        r.receiptState.global.latestOwnReceipt == null,
  );
  for (final room in rooms.toList()) {
    try {
      final eventId = await latestEventId(client, room.id);
      if (eventId == null) continue;
      await room.setReadMarker(eventId, mRead: eventId, public: false);
    } catch (e) {
      Logs().w('Einladungs-Zähler in ${room.id} nicht gelöscht', e);
    }
  }
}

/// Das neueste Ereignis eines Raums vom Server, auch ein Zustandsereignis.
Future<EventId?> latestEventId(Client client, RoomId roomId) async {
  final resp = await client.getRoomEvents(roomId, Direction.b, limit: 1);
  return resp.chunk.firstOrNull?.eventId;
}
