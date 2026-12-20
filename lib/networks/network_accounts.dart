import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/networks_page.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bridge_status.dart';
import 'login_texts.dart';
import 'provisioning.dart';

/// Ein Netz unter „Netze verbinden“: welche Bridge, wie man sie erreicht und
/// wie die Anmeldung heißt.
///
/// bridgev2-Bridges ([slug] gesetzt) verwaltet die App über die
/// Provisioning-API. Discord (v0.7) und Google Chat (Python) kennen die API
/// nicht: Dort schickt die App Befehle unsichtbar und stumm in den Bot-Chat.
class NetworkSpec {
  final BridgeSpec bridge;

  /// Pfadstück unter `/_matrix/provision/<slug>/`, null bei alten Bridges.
  final String? slug;

  const NetworkSpec(this.bridge, {this.slug});

  /// Fester Name des Netzes (Logs); in der Oberfläche [displayName].
  String get label => bridge.label;

  /// Name in der Sprache der App.
  String displayName(L10n l10n) => bridge.displayName(l10n);

  /// Wo man in der App des Netzes den QR-Code scannt.
  String? qrHint(L10n l10n) => switch (slug) {
    'whatsapp' => l10n.networkQrHintWhatsapp,
    'signal' => l10n.networkQrHintSignal,
    'telegram' => l10n.networkQrHintTelegram,
    'steam' => l10n.networkQrHintSteam,
    _ => null,
  };
  String get asset => bridge.asset;
  String get botLocalpart => bridge.botLocalpart;
  bool get usesProvisioning => slug != null;
}

const networkSpecs = [
  NetworkSpec(
    BridgeSpec('WhatsApp', 'whatsapp', 'whatsappbot', 'list-logins'),
    slug: 'whatsapp',
  ),
  NetworkSpec(
    BridgeSpec('Signal', 'signal', 'signalbot', 'list-logins'),
    slug: 'signal',
  ),
  NetworkSpec(
    BridgeSpec('Telegram', 'telegram', 'telegrambot', 'list-logins'),
    slug: 'telegram',
  ),
  NetworkSpec(
    BridgeSpec('Steam', 'steam', 'steambot', 'list-logins'),
    slug: 'steam',
  ),
  NetworkSpec(
    BridgeSpec('E-Mail', 'email', 'emailbot', 'list-logins'),
    slug: 'email',
  ),
  NetworkSpec(
    BridgeSpec('Zuhause', 'zuhause', 'zuhausebot', 'list-logins'),
    slug: 'zuhause',
  ),
  NetworkSpec(
    BridgeSpec('TeamSpeak', 'teamspeak', 'teamspeakbot', 'list-logins'),
    slug: 'teamspeak',
  ),
  NetworkSpec(
    BridgeSpec('D&D Studio', 'dndstudio', 'dndstudiobot', 'list-logins'),
    slug: 'dndstudio',
  ),
  NetworkSpec(BridgeSpec('Discord', 'discord', 'discordbot', 'ping')),
  NetworkSpec(BridgeSpec('Google Chat', 'googlechat', 'googlechatbot', 'ping')),
];

/// Name eines Anmeldewegs in der Sprache der App; sonst der der Bridge.
String loginFlowLabel(L10n l10n, BridgeLoginFlow flow, {String? slug}) =>
    loginFlowName(l10n, slug, flow);

/// Ein verbundenes Konto, wie die Seite es zeigt.
class NetworkAccount {
  /// Kennung in der Bridge (für `logout`).
  final String id;

  /// Name, Nummer oder Adresse.
  final String title;

  /// Nummer, Adresse oder Benutzername, wenn sie nicht schon [title] sind.
  final String? detail;

  /// bridgev2-Zustand, leer, wenn die Bridge keinen nennt.
  final String state;

  /// Fehlertext der Bridge, falls einer da ist.
  final String? problem;

  const NetworkAccount({
    required this.id,
    required this.title,
    this.detail,
    this.state = '',
    this.problem,
  });

  factory NetworkAccount.fromProvisioning(ProvisioningLogin login) {
    final contact = login.phone ?? login.email ?? login.username;
    final title = login.name.isNotEmpty ? login.name : (contact ?? login.id);
    final detail = contact != null && contact != title
        ? contact
        : (login.id != title && !_looksInternal(login.id) ? login.id : null);
    final problem = [
      ?login.message,
      if (login.message == null) ?login.error,
    ].join(': ');
    return NetworkAccount(
      id: login.id,
      title: title,
      detail: detail,
      state: login.state,
      problem: problem.isEmpty ? null : problem,
    );
  }

  factory NetworkAccount.fromBridgeLogin(BridgeLogin login) => NetworkAccount(
    id: login.id,
    title: login.name.isNotEmpty ? login.name : login.id,
    detail: login.name.isNotEmpty && login.name != login.id ? login.id : null,
    state: login.state,
  );

  BridgeHealth get health =>
      state.isEmpty ? BridgeHealth.ok : bridgeStateHealth(state);

  /// „verbunden“, „abgemeldet“, „Fehler“ …; ohne Zustand „angemeldet“.
  String statusText(L10n l10n) => state.isEmpty
      ? l10n.networkAccountSignedIn
      : bridgeStateText(l10n, state);
}

/// IDs, die nur die Bridge versteht (UUIDs, lange Ziffernfolgen von Steam
/// oder Signal), zeigt die Seite nicht als Detail.
bool _looksInternal(String id) =>
    RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-').hasMatch(id) ||
    RegExp(r'^\d{12,}$').hasMatch(id);

/// Woher der Stand eines Netzes kommt.
enum NetworkSource { provisioning, botChat }

/// Stand eines Netzes: Konten, Anmeldewege, Fehler.
class NetworkOverview {
  final NetworkSpec spec;
  final List<NetworkAccount> accounts;
  final List<BridgeLoginFlow> flows;

  /// Auf dem Server gibt es die Bridge nicht (kein Bot).
  final bool notConfigured;

  /// Laden gescheitert ([BridgeCheckFailure], Ausnahme oder Fehlertext);
  /// [accounts] ist dann leer oder ein alter Stand. Text: [errorText].
  final Object? error;

  /// Antwort des Bots, die der Parser nicht verstand (gekürzt).
  final String? unreadReply;

  /// Die Provisioning-API ist von hier aus nicht erreichbar.
  final bool provisioningUnavailable;

  final NetworkSource source;
  final DateTime? checkedAt;

  /// bridgev2 ohne Bot-Chat und ohne API: angemeldet oder nicht, ist offen.
  final bool loginUnknown;

  const NetworkOverview({
    required this.spec,
    this.accounts = const [],
    this.flows = const [],
    this.notConfigured = false,
    this.error,
    this.unreadReply,
    this.provisioningUnavailable = false,
    this.source = NetworkSource.provisioning,
    this.checkedAt,
    this.loginUnknown = false,
  });

  factory NetworkOverview.fromWhoami(
    NetworkSpec spec,
    ProvisioningWhoami whoami,
    DateTime at,
  ) => NetworkOverview(
    spec: spec,
    accounts: whoami.logins.map(NetworkAccount.fromProvisioning).toList(),
    flows: whoami.flows,
    checkedAt: at,
  );

  /// Aus der Antwort des Bots auf `list-logins` oder `ping`.
  factory NetworkOverview.fromCheck(
    NetworkSpec spec,
    BridgeCheck check, {
    bool provisioningUnavailable = false,
  }) => NetworkOverview(
    spec: spec,
    accounts: check.logins.map(NetworkAccount.fromBridgeLogin).toList(),
    error: check.failure ?? check.error,
    unreadReply: check.raw,
    notConfigured: check.failure == BridgeCheckFailure.notConfigured,
    provisioningUnavailable: provisioningUnavailable,
    source: NetworkSource.botChat,
    checkedAt: check.checkedAt,
    loginUnknown: check.noBotChat,
  );

  bool get connected => accounts.isNotEmpty;

  /// Postfächer der Mail-Bridge, frisch über die API geladen: Nur dann
  /// stimmen die Kennungen für `mail_settings` (Signatur).
  bool get hasMailSettings =>
      spec.slug == 'email' &&
      source == NetworkSource.provisioning &&
      !provisioningUnavailable;

  /// Schlechtester Zustand aller Konten.
  BridgeHealth get health {
    if (notConfigured) return BridgeHealth.unknown;
    if ((error != null || unreadReply != null) && accounts.isEmpty) {
      return BridgeHealth.error;
    }
    if (accounts.isEmpty) return BridgeHealth.unknown;
    return accounts
        .map((a) => a.health)
        .reduce((a, b) => a.index >= b.index ? a : b);
  }

  /// [error] oder die unverstandene Antwort zur Anzeige, null ohne Fehler.
  String? errorText(L10n l10n) => switch (error) {
    null => switch (unreadReply) {
      null => null,
      final raw => l10n.networkReplyNotUnderstood(raw),
    },
    final BridgeCheckFailure f => f.text(l10n),
    final LocalizedError e => e.message(l10n),
    final e => '$e',
  };

  /// Eine Zeile unter dem Netz: „2 Konten, alle verbunden“ …
  String summary(L10n l10n) {
    if (notConfigured) return l10n.networkNotConfigured;
    if (accounts.isEmpty) {
      final error = errorText(l10n);
      if (error != null) return error;
      if (checkedAt == null) return l10n.networkNotChecked;
      if (loginUnknown) return l10n.networkLoginUnknown;
      return l10n.networkNotConnected;
    }
    final problems = accounts
        .where((a) => a.health.index >= BridgeHealth.warning.index)
        .length;
    if (problems == 0) {
      return accounts.length == 1
          ? l10n.networkConnected
          : l10n.networkAccountsAllConnected(accounts.length);
    }
    if (accounts.length == 1) return accounts.single.statusText(l10n);
    return l10n.networkAccountsWithProblems(accounts.length, problems);
  }

  /// Ob man hier ein (weiteres) Konto verbinden kann.
  bool get canConnect =>
      !notConfigured &&
      (!spec.usesProvisioning ||
          (!provisioningUnavailable && flows.isNotEmpty));
}

/// Liest die Antwort einer bridgev2-Bridge auf `logout <id>` im Bot-Chat.
/// Null bei Erfolg, sonst der Text der Bridge.
String? parseLogoutReply(L10n l10n, String reply) {
  final text = reply.split('\n').first.trim();
  if (RegExp(r'logged out|abgemeldet', caseSensitive: false).hasMatch(text)) {
    return null;
  }
  return text.isEmpty ? l10n.networkLogoutNoReply : text;
}

/// Der Provisioning-Client der App für [spec], angemeldet mit dem
/// Zugangstoken des Matrix-Kontos.
BridgeProvisioning provisioningFor(Client client, NetworkSpec spec) =>
    BridgeProvisioning(
      homeserver: client.homeserver!,
      slug: spec.slug!,
      userId: client.userID!,
      accessToken: () => client.accessToken!,
    );

/// Das Netz der Mail-Bridge (matrimail).
final mailNetworkSpec = networkSpecs.firstWhere((s) => s.slug == 'email');

/// Die Einstellungen des Nutzers in der Mail-Bridge, wenn er sie nutzt:
/// mindestens ein Postfach und eine Bridge, die `mail_user_settings` kennt.
/// Sonst null: keine Bridge, kein Postfach, ältere Version (404) oder nicht
/// erreichbar.
Future<MailUserSettings?> usableMailUserSettings(BridgeProvisioning api) async {
  try {
    final (whoami, settings) = await (
      api.whoami(),
      api.mailUserSettings(),
    ).wait;
    return whoami.logins.isEmpty ? null : settings;
  } catch (e) {
    Logs().i('Mail-Bridge: keine Einstellungen für den Nutzer ($e)');
    return null;
  }
}

bool _isUnavailable(Object e) =>
    (e is ProvisioningException && e.unavailable) ||
    e is SocketException ||
    e is HandshakeException ||
    e is TimeoutException;

/// Lädt den Stand eines Netzes.
///
/// bridgev2: über die Provisioning-API, ohne Nachricht. Ist die API nicht
/// erreichbar, nimmt es den letzten gespeicherten Stand aus dem Bot-Chat;
/// einen neuen Befehl schickt es nur mit [viaBotChat] (auf Tipp).
/// Discord und Google Chat: nur mit [viaBotChat] ein stummes `ping`, sonst
/// der gespeicherte Stand.
Future<NetworkOverview> loadNetworkOverview(
  Client client,
  SharedPreferences store,
  NetworkSpec spec, {
  bool viaBotChat = false,
}) async {
  final botId = '@${spec.botLocalpart}:${client.userID!.domain}';
  if (!await bridgeBotExists(client, botId)) {
    return NetworkOverview(spec: spec, notConfigured: true);
  }
  var unavailable = false;
  if (spec.usesProvisioning) {
    final api = provisioningFor(client, spec);
    try {
      return NetworkOverview.fromWhoami(
        spec,
        await api.whoami(),
        DateTime.now(),
      );
    } catch (e) {
      if (!_isUnavailable(e)) {
        Logs().w('Provisioning ${spec.label}', e);
        return NetworkOverview(spec: spec, error: e);
      }
      Logs().i('Provisioning ${spec.label} nicht erreichbar: $e');
      unavailable = true;
    } finally {
      api.close();
    }
  }
  final BridgeCheck? check;
  if (viaBotChat) {
    check = await checkBridgeGuarded(
      () => checkBridge(
        client,
        spec.bridge,
        // Discord und Google Chat gehen nur über den Bot-Chat.
        createBotChat: spec.bridge.isLegacy,
      ),
    );
    await storeBridgeCheck(store, spec.bridge, check);
  } else {
    check = storedBridgeChecks(store)[spec.botLocalpart];
  }
  if (check == null) {
    return NetworkOverview(
      spec: spec,
      provisioningUnavailable: unavailable,
      source: NetworkSource.botChat,
    );
  }
  return NetworkOverview.fromCheck(
    spec,
    check,
    provisioningUnavailable: unavailable,
  );
}

/// Trennt das Konto [account]: bridgev2 über die API (sonst `logout <id>`
/// stumm im Bot-Chat), Discord und Google Chat mit `logout`.
Future<void> disconnectAccount(
  L10n l10n,
  Client client,
  NetworkOverview overview,
  NetworkAccount account,
) async {
  final spec = overview.spec;
  if (spec.usesProvisioning && !overview.provisioningUnavailable) {
    final api = provisioningFor(client, spec);
    try {
      await api.logout(account.id);
      return;
    } finally {
      api.close();
    }
  }
  final reply = await bridgeCommandReply(
    client,
    spec.botLocalpart,
    spec.usesProvisioning ? 'logout ${account.id}' : 'logout',
  );
  if (spec.usesProvisioning) {
    final problem = parseLogoutReply(l10n, reply);
    if (problem != null) throw Exception(problem);
  }
}

/// Speichert eine Prüfung per Bot-Chat (gleicher Schlüssel wie früher der
/// Debug-Bereich, alte Stände bleiben lesbar).
Future<void> storeBridgeCheck(
  SharedPreferences store,
  BridgeSpec spec,
  BridgeCheck check,
) async {
  final all = storedBridgeChecks(store)..[spec.botLocalpart] = check;
  await store.setString(
    bridgeStatusStoreKey,
    jsonEncode({for (final e in all.entries) e.key: e.value.toJson()}),
  );
}

/// Alle gespeicherten Prüfungen per Bot-Chat, nach Bot.
Map<String, BridgeCheck> storedBridgeChecks(SharedPreferences store) {
  final raw = store.getString(bridgeStatusStoreKey);
  if (raw == null) return {};
  try {
    final json = (jsonDecode(raw) as Map).cast<String, Object?>();
    return {
      for (final e in json.entries)
        if (e.value is Map)
          e.key: BridgeCheck.fromJson((e.value as Map).cast<String, Object?>()),
    };
  } catch (e) {
    Logs().w('Gespeicherter Bridge-Zustand unlesbar', e);
    return {};
  }
}
