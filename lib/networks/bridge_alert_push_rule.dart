import 'package:matrix/matrix.dart';

/// Meldet sich eine Bridge ab (Google Chat: 401, Cookies abgelaufen), schreibt
/// ihr Bot das in den Bot-Chat. Der ist stumm, damit Antworten auf Befehle der
/// App nichts melden (`bridgeCommandReply`), und so blieb auch die Abmeldung
/// still. Diese Regel auf dem Server meldet nur solche Nachrichten: mit
/// `fi.mau.bridge_state` und dem Zustand `BAD_CREDENTIALS`.
///
/// Der Server liest dafür den Inhalt; in verschlüsselten Nachrichten eines
/// Bots findet er ihn nicht.
const bridgeAlertRuleId = 'de.deltastone.bridge_alert';

const bridgeAlertActions = <Object>[
  'notify',
  {'set_tweak': 'sound', 'value': 'default'},
  // Hervorgehoben zählt der stumme Bot-Chat auch als ungelesen.
  {'set_tweak': 'highlight'},
];

List<PushCondition> bridgeAlertConditions(String domain) => [
  PushCondition(kind: 'event_match', key: 'type', pattern: 'm.room.message'),
  PushCondition(kind: 'event_match', key: 'sender', pattern: '@*bot:$domain'),
  PushCondition(
    kind: 'event_match',
    key: r'content.fi\.mau\.bridge_state.state_event',
    pattern: 'BAD_CREDENTIALS',
  ),
];

/// Über welche Regel die Bridge-Regel muss: Die erste passende gewinnt, und
/// eine neue Stummschaltung kommt ganz nach oben. [ok], wenn sie schon oben
/// steht; sonst [before] = die bisher oberste eigene Regel (null: keine da).
({bool ok, String? before}) bridgeAlertPlacement(PushRuleSet? rules) {
  final first = (rules?.override ?? const <PushRule>[])
      .where((rule) => !rule.default$)
      .firstOrNull;
  if (first?.ruleId == bridgeAlertRuleId) return (ok: true, before: null);
  return (ok: false, before: first?.ruleId);
}

/// Legt die Regel an oder holt sie wieder nach oben. [above]: eine gerade
/// angelegte Regel, die der Sync noch nicht gebracht hat. Fehler nur ins Log.
Future<void> ensureBridgeAlertPushRule(Client client, {String? above}) async {
  final domain = client.userID?.domain;
  if (domain == null) return;
  final placement = bridgeAlertPlacement(client.globalPushRules);
  if (above == null && placement.ok) return;
  try {
    await client.setPushRule(
      PushRuleKind.override,
      bridgeAlertRuleId,
      bridgeAlertActions,
      before: above ?? placement.before,
      conditions: bridgeAlertConditions(domain),
    );
  } catch (e) {
    Logs().w('Push-Regel $bridgeAlertRuleId nicht angelegt', e);
  }
}
