import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/room_push_rule_state_extension.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/toast.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'bridge_alert_push_rule.dart';
import 'bridge_status.dart';
import 'discord_login_page.dart';
import 'google_chat_login_page.dart';
import 'login_texts.dart';
import 'network_accounts.dart';
import 'network_login_page.dart';
import 'provisioning.dart';

/// Netze verbinden: alle Bridges auf dem eigenen Server mit ihren Konten und
/// deren Zustand, Verbinden und Trennen, ohne dass man je einen Bot-Chat
/// sieht.
///
/// bridgev2-Bridges (WhatsApp, Signal, Telegram, Steam, E-Mail, Zuhause,
/// TeamSpeak) spricht die Seite über die Provisioning-API an
/// (`provisioning.dart`). Discord (v0.7) und Google Chat (Python) kennen die
/// API nicht: Dort gehen Befehle stumm in den Bot-Chat, die Anmeldung läuft
/// im App-Fenster ([connectDiscord], [connectGoogleChat]).
class NetworksPage extends StatefulWidget {
  const NetworksPage({super.key});

  @override
  State<NetworksPage> createState() => _NetworksPageState();
}

class _NetworksPageState extends State<NetworksPage> {
  final _overviews = <String, NetworkOverview>{};
  final _loading = <String>{};
  bool _started = false;

  Client get _client => Matrix.of(context).client;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // Beim Öffnen nur, was nichts in einen Bot-Chat schickt: die API und
    // gespeicherte Stände.
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAll());
  }

  Future<void> _loadAll({bool viaBotChat = false}) => Future.wait([
    for (final s in networkSpecs) _load(s, viaBotChat: viaBotChat),
  ]);

  Future<void> _load(NetworkSpec spec, {bool viaBotChat = false}) async {
    if (_loading.contains(spec.botLocalpart)) return;
    final client = _client;
    final store = Matrix.of(context).store;
    setState(() => _loading.add(spec.botLocalpart));
    NetworkOverview overview;
    try {
      overview = await loadNetworkOverview(
        client,
        store,
        spec,
        viaBotChat: viaBotChat,
      );
    } catch (e) {
      Logs().w('Stand von ${spec.label} nicht geladen', e);
      overview = NetworkOverview(spec: spec, error: '$e');
    }
    if (!mounted) return;
    setState(() {
      _loading.remove(spec.botLocalpart);
      _overviews[spec.botLocalpart] = overview;
    });
  }

  Future<void> _connect(NetworkSpec spec) async {
    final overview = _overviews[spec.botLocalpart];
    if (!spec.usesProvisioning) {
      final ok = spec.botLocalpart == 'discordbot'
          ? await connectDiscord(context)
          : await connectGoogleChat(context);
      if (ok && mounted) await _load(spec, viaBotChat: true);
      return;
    }
    if (overview == null || overview.flows.isEmpty) return;
    final flow = overview.flows.length == 1
        ? overview.flows.single
        : await _pickFlow(spec, overview.flows);
    if (flow == null || !mounted) return;
    final connected = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) =>
            NetworkLoginPage(client: _client, spec: spec, flow: flow),
      ),
    );
    if (mounted) {
      await _load(spec);
      if (connected == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              L10n.of(
                context,
              ).networkConnectedSnack(spec.displayName(L10n.of(context))),
            ),
          ),
        );
      }
    }
  }

  Future<BridgeLoginFlow?> _pickFlow(
    NetworkSpec spec,
    List<BridgeLoginFlow> flows,
  ) => showModalBottomSheet<BridgeLoginFlow>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              L10n.of(
                context,
              ).networkHowToSignIn(spec.displayName(L10n.of(context))),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final flow in flows)
            ListTile(
              title: Text(
                loginFlowLabel(L10n.of(context), flow, slug: spec.slug),
              ),
              subtitle: switch (loginFlowDescription(
                L10n.of(context),
                spec.slug,
                flow,
              )) {
                final d? => Text(d),
                null => null,
              },
              trailing: const Icon(Icons.chevron_right_outlined),
              onTap: () => Navigator.of(context).pop(flow),
            ),
        ],
      ),
    ),
  );

  Future<void> _disconnect(
    NetworkOverview overview,
    NetworkAccount account,
  ) async {
    final spec = overview.spec;
    final l10n = L10n.of(context);
    final answer = await showOkCancelAlertDialog(
      context: context,
      title: l10n.networkDisconnectTitle(account.title),
      message: l10n.networkDisconnectMessage(spec.displayName(l10n)),
      okLabel: l10n.networkDisconnect,
      cancelLabel: l10n.cancel,
      isDestructive: true,
    );
    if (answer != OkCancelResult.ok || !mounted) return;
    final result = await showFutureLoadingDialog(
      context: context,
      future: () => disconnectAccount(l10n, _client, overview, account),
    );
    if (!mounted) return;
    if (result.error == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.networkDisconnected(account.title))),
      );
    }
    await _load(spec, viaBotChat: overview.source == NetworkSource.botChat);
  }

  /// Signatur eines Postfachs: lädt sie von der Mail-Bridge, zeigt sie zum
  /// Bearbeiten und speichert sie dort. Die Bridge hängt sie beim Senden an
  /// jede Mail; die App fügt sie nie selbst in den Text.
  Future<void> _editSignature(
    NetworkOverview overview,
    NetworkAccount account,
  ) async {
    final l10n = L10n.of(context);
    final spec = overview.spec;
    final loaded = await showFutureLoadingDialog(
      context: context,
      future: () => _mailBridge(spec, (api) => api.mailSettings(account.id)),
    );
    if (!mounted || loaded.error != null) return;
    final current = loaded.result;
    if (current == null) {
      showToast(context, l10n.mailSignatureUnsupported, error: true);
      return;
    }
    final input = await showTextInputDialog(
      context: context,
      title: l10n.mailSignature,
      message: l10n.mailSignatureMessage,
      initialText: current.signature,
      okLabel: l10n.save,
      cancelLabel: l10n.cancel,
      minLines: 3,
      maxLines: 8,
      maxLength: MailAccountSettings.maxSignatureLength,
      keyboardType: TextInputType.multiline,
    );
    if (input == null || input == current.signature || !mounted) return;
    final saved = await showFutureLoadingDialog(
      context: context,
      future: () => _mailBridge(
        spec,
        (api) => api.setMailSettings(account.id, signature: input),
      ),
    );
    if (!mounted || saved.error != null) return;
    showToast(
      context,
      saved.result == null
          ? l10n.mailSignatureUnsupported
          : l10n.mailSignatureSaved,
      error: saved.result == null,
    );
  }

  /// Ruft die Mail-Bridge über die API; null, wenn sie den Pfad noch nicht
  /// kennt (ältere Version).
  Future<T?> _mailBridge<T>(
    NetworkSpec spec,
    Future<T> Function(BridgeProvisioning api) call,
  ) async {
    final api = provisioningFor(_client, spec);
    try {
      return await call(api);
    } on ProvisioningException catch (e) {
      if (e.unknownRoute) return null;
      rethrow;
    } finally {
      api.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: Center(
          child: BackButton(onPressed: () => context.go('/rooms/settings')),
        ),
        title: Text(l10n.networkPageTitle),
        actions: [
          IconButton(
            tooltip: l10n.networkCheckAll,
            icon: const Icon(Icons.refresh_outlined),
            onPressed: _loading.isEmpty
                ? () => _loadAll(viaBotChat: true)
                : null,
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final spec in networkSpecs) ...[
            _NetworkSection(
              spec: spec,
              overview: _overviews[spec.botLocalpart],
              loading: _loading.contains(spec.botLocalpart),
              onConnect: () => _connect(spec),
              onDisconnect: _disconnect,
              onEditSignature: _editSignature,
            ),
            const Divider(height: 1),
          ],
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              l10n.networkPageFooter,
              style: theme.textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _NetworkSection extends StatelessWidget {
  final NetworkSpec spec;
  final NetworkOverview? overview;
  final bool loading;
  final VoidCallback onConnect;
  final void Function(NetworkOverview, NetworkAccount) onDisconnect;

  /// Tipp auf ein Postfach der Mail-Bridge ([NetworkOverview.hasMailSettings]).
  final void Function(NetworkOverview, NetworkAccount) onEditSignature;

  const _NetworkSection({
    required this.spec,
    required this.overview,
    required this.loading,
    required this.onConnect,
    required this.onDisconnect,
    required this.onEditSignature,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final o = overview;
    final subtitle = o == null
        ? l10n.networkLoading
        : [
            o.summary(l10n),
            if (o.provisioningUnavailable)
              o.checkedAt == null
                  ? l10n.networkApiUnreachable
                  : l10n.networkApiUnreachableBotChat,
            if (o.source == NetworkSource.botChat && o.checkedAt != null)
              _checkedText(l10n, o.checkedAt!),
          ].join('\n');
    final connected = o?.connected ?? false;
    final connectLabel = switch (spec.botLocalpart) {
      'teamspeakbot' when connected => l10n.networkReconnect,
      'discordbot' || 'googlechatbot' when connected => l10n.networkSignInAgain,
      _ when connected => l10n.networkConnectAnother,
      _ => l10n.networkConnect,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: CircleAvatar(
            backgroundImage: AssetImage('assets/networks/${spec.asset}.png'),
          ),
          title: Text(spec.displayName(l10n)),
          // Messenger: „Lade …“ blendet in die Zusammenfassung über.
          subtitle: MotionFade(child: Text(subtitle, key: ValueKey(subtitle))),
          isThreeLine: subtitle.contains('\n'),
          // Kreisel und Zustandssymbol wechseln mit Blenden.
          trailing: MotionSwitcher(
            child: loading
                ? const SizedBox.square(
                    key: ValueKey('loading'),
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : o == null
                ? const SizedBox.shrink(key: ValueKey('none'))
                : healthIcon(theme, o.health),
          ),
        ),
        // Konten und Verbinden klappen nach dem Laden auf; kommt ein Konto
        // dazu oder geht eins, gleitet die Höhe mit.
        MotionReveal(
          child: o == null
              ? null
              : MotionSize(
                  alignment: Alignment.topCenter,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final account in o.accounts)
                        ListTile(
                          contentPadding: const EdgeInsets.only(
                            left: 72,
                            right: 8,
                          ),
                          dense: true,
                          leading: MotionSwitcher(
                            child: healthIcon(theme, account.health, size: 20),
                          ),
                          title: Text(account.title),
                          subtitle: Text(
                            [
                              ?account.detail,
                              account.statusText(l10n),
                              ?account.problem,
                            ].join(' · '),
                          ),
                          // Postfach: Tipp öffnet die Signatur.
                          onTap: o.hasMailSettings && !loading
                              ? () => onEditSignature(o, account)
                              : null,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Postfach: der Stift zeigt, dass die Zeile die
                              // Signatur öffnet.
                              if (o.hasMailSettings)
                                IconButton(
                                  tooltip: l10n.mailSignature,
                                  icon: const Icon(Icons.edit_note_outlined),
                                  onPressed: loading
                                      ? null
                                      : () => onEditSignature(o, account),
                                ),
                              IconButton(
                                tooltip: l10n.networkDisconnect,
                                icon: const Icon(Icons.link_off_outlined),
                                onPressed: loading
                                    ? null
                                    : () => onDisconnect(o, account),
                              ),
                            ],
                          ),
                        ),
                      if (!o.notConfigured)
                        Padding(
                          padding: const EdgeInsets.only(left: 64, bottom: 8),
                          child: MotionFade(
                            alignment: AlignmentDirectional.centerStart,
                            child: o.canConnect
                                ? Align(
                                    key: const ValueKey('connect'),
                                    alignment: AlignmentDirectional.centerStart,
                                    child: TextButton.icon(
                                      onPressed: loading ? null : onConnect,
                                      icon: MotionSwitcher(
                                        child: Icon(
                                          connected
                                              ? Icons.add_link_outlined
                                              : Icons.link_outlined,
                                          key: ValueKey(connected),
                                        ),
                                      ),
                                      label: MotionFade(
                                        alignment:
                                            AlignmentDirectional.centerStart,
                                        child: Text(
                                          connectLabel,
                                          key: ValueKey(connectLabel),
                                        ),
                                      ),
                                    ),
                                  )
                                : o.provisioningUnavailable
                                ? Padding(
                                    key: const ValueKey('api-hint'),
                                    padding: const EdgeInsets.fromLTRB(
                                      8,
                                      0,
                                      16,
                                      4,
                                    ),
                                    child: Text(
                                      l10n.networkSignInOnlyViaApi,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  )
                                : const SizedBox.shrink(key: ValueKey('none')),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

/// Symbol in der Farbe des Zustands.
Widget healthIcon(ThemeData theme, BridgeHealth health, {double? size}) {
  final (icon, color) = switch (health) {
    BridgeHealth.ok => (Icons.check_circle_outline, theme.appColors.success),
    BridgeHealth.pending => (Icons.sync_outlined, theme.colorScheme.primary),
    BridgeHealth.warning => (
      Icons.warning_amber_outlined,
      theme.appColors.warning,
    ),
    BridgeHealth.error => (Icons.error_outline, theme.colorScheme.error),
    BridgeHealth.unknown => (
      Icons.radio_button_unchecked,
      theme.colorScheme.onSurfaceVariant,
    ),
  };
  // Messenger: Key je Zustand, damit ein MotionSwitcher den Wechsel zeigt.
  return Icon(icon, key: ValueKey(health), color: color, size: size);
}

/// „Geprüft heute 21:40“, „Geprüft am 12.12. 21:40“ …
String _checkedText(L10n l10n, DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final time = '${two(t.hour)}:${two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) {
    return l10n.networkCheckedToday(time);
  }
  final (day, month) = (two(t.day), two(t.month));
  return t.year == now.year
      ? l10n.networkCheckedOn(day, month, time)
      : l10n.networkCheckedOnWithYear(day, month, '${t.year}', time);
}

/// Öffnet das Anmeldefenster und gibt die Cookies stumm an @googlechatbot.
/// `login-cookie` ersetzt eine alte Anmeldung, daher geht das auch zum
/// Neu-Anmelden. True, wenn die Bridge die Anmeldung angenommen hat.
Future<bool> connectGoogleChat(BuildContext context) async {
  final cookies = await Navigator.of(context).push<Map<String, String>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const GoogleChatLoginPage(),
    ),
  );
  if (cookies == null || !context.mounted) return false;
  return _runHidden(context, 'googlechatbot', [
    'login-cookie ${jsonEncode(cookies)}',
  ]);
}

/// Öffnet das Anmeldefenster und gibt den Token stumm an @discordbot. Die
/// Bridge lehnt `login-token` ab, solange sie noch einen alten Token hat,
/// daher vorher `logout` (beendet nur die Verbindung der Bridge, die Räume
/// bleiben).
Future<bool> connectDiscord(BuildContext context) async {
  final token = await Navigator.of(context).push<String>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const DiscordLoginPage(),
    ),
  );
  if (token == null || !context.mounted) return false;
  return _runHidden(context, 'discordbot', [
    'logout',
    'login-token user $token',
  ]);
}

/// Schickt [commands] stumm an den Bot und zeigt die letzte Antwort kurz
/// an. Der Bot-Chat bleibt unsichtbar.
Future<bool> _runHidden(
  BuildContext context,
  String botLocalpart,
  List<String> commands,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await showFutureLoadingDialog(
    context: context,
    future: () async {
      var reply = '';
      for (final command in commands) {
        reply = await bridgeCommandReply(
          Matrix.of(context).client,
          botLocalpart,
          command,
          timeout: const Duration(seconds: 60),
        );
      }
      return reply.split('\n').first.trim();
    },
  );
  final reply = result.result;
  if (reply == null) return false;
  final failed = RegExp(
    r'fail|error|invalid|incorrect|fehl',
    caseSensitive: false,
  ).hasMatch(reply);
  messenger.showSnackBar(SnackBar(content: Text(reply)));
  return !failed;
}

/// Schickt [command] in den Direktchat mit dem Bot einer Bridge und gibt
/// seine Antwort zurück: Text und HTML, durch einen Zeilenumbruch getrennt.
///
/// Als Antwort zählt nur eine Nachricht des Bots, die der Server nach dem
/// Befehl einsortiert hat: Ein neuer Bot-Chat beginnt mit einer Begrüßung,
/// die sonst als Antwort durchginge. Verschlüsselte Antworten werden
/// entschlüsselt, auch wenn ihr Schlüssel erst etwas später kommt.
/// Räume mit dem Bot, in die der Server die Befehle der App abgelehnt hat
/// (`M_FORBIDDEN`, etwa weil man dort zu wenig Rechte hat). Sie zählen nicht
/// mehr als Befehlschat; die App nimmt einen anderen oder legt einen an.
final Set<String> _forbiddenBotRooms = {};

Future<String> bridgeCommandReply(
  Client client,
  String botLocalpart,
  String command, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final botId = '@$botLocalpart:${client.userID!.domain}';
  final room = await _botDirectChat(client, botId);
  // Messenger: Antworten auf Befehle der App sollen keine Mitteilungen
  // auslösen (am 15.12.2026 kamen sonst Dutzende von Steam), auch nicht als
  // Push auf andere Geräte. Die Regel gilt auf dem Server für alle Geräte.
  if (room.pushRuleState != PushRuleState.dontNotify) {
    try {
      await room.setEffectivePushRuleState(PushRuleState.dontNotify);
      // Die neue Regel steht jetzt ganz oben; Abmeldungen sollen trotzdem
      // melden.
      await ensureBridgeAlertPushRule(client, above: room.id);
    } catch (e) {
      Logs().w('Bot-Chat nicht stumm', e);
    }
  }
  final candidates = <Event>[];
  final completer = Completer<Event>();
  DateTime? commandAt;
  void consider(Event e) {
    final at = commandAt;
    if (at == null || completer.isCompleted) return;
    if (!e.originServerTs.isBefore(at)) completer.complete(e);
  }

  final sub = client.onTimelineEvent.stream
      .where(
        (e) =>
            e.roomId == room.id &&
            e.senderId == botId &&
            (e.type == EventTypes.Message || e.type == EventTypes.Encrypted),
      )
      .listen((e) async {
        final event = await _decryptedBotEvent(client, e);
        if (event == null) return;
        candidates.add(event);
        consider(event);
      });
  try {
    final String? eventId;
    try {
      eventId = await room.sendTextEvent(
        command,
        parseMarkdown: false,
        parseCommands: false,
      );
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_FORBIDDEN ||
          !_forbiddenBotRooms.add(room.id)) {
        rethrow;
      }
      Logs().w('Bot-Chat ${room.id} nimmt keine Befehle an: ${e.errorMessage}');
      await sub.cancel();
      return await bridgeCommandReply(
        client,
        botLocalpart,
        command,
        timeout: timeout,
      );
    }
    if (eventId == null) throw BridgeBotException(botId);
    final own = await client.getOneRoomEvent(room.id, EventId(eventId));
    commandAt = own.originServerTs;
    candidates.forEach(consider);
    final event = await completer.future.timeout(timeout);
    // Messenger: Die Antwort auf einen Befehl der App ist gelesen; sonst
    // taucht der Bot-Chat in der Chatliste auf (siehe isBridgeBotChat).
    unawaited(
      room
          .setReadMarker(event.eventId, mRead: event.eventId)
          .catchError(
            (Object e) => Logs().w('Lesemarke im Bot-Chat nicht gesetzt', e),
          ),
    );
    return '${event.body}\n${event.formattedText}';
  } finally {
    await sub.cancel();
  }
}

/// [event] entschlüsselt, wenn nötig; wartet bis zu zehn Sekunden auf den
/// Schlüssel. Null, wenn es keine Textnachricht ist oder offen bleibt.
Future<Event?> _decryptedBotEvent(Client client, Event event) async {
  var e = event;
  for (var i = 0; e.type == EventTypes.Encrypted && i < 10; i++) {
    if (i > 0) await Future.delayed(const Duration(seconds: 1));
    final encryption = client.encryption;
    if (encryption == null) return null;
    try {
      e = await encryption.decryptRoomEvent(event);
    } catch (_) {}
  }
  return e.type == EventTypes.Message ? e : null;
}

final _botExists = <String, bool>{};

/// Ob es den Bot einer Bridge auf dem Server gibt, je Sitzung einmal
/// gefragt: Sitzt er in einem Raum, sonst sein Profil (höchstens fünf
/// Sekunden). Ohne Antwort false, aber nicht gemerkt.
Future<bool> bridgeBotExists(Client client, String botId) async {
  final known = _botExists[botId];
  if (known != null) return known;
  // Nur ein Bot, der einem Raum beigetreten ist, zählt; eingeladen ist auch
  // ein Nutzer, den es nicht gibt (so ein Rest vom ersten Versuch).
  final inRoom = client.rooms.any(
    (r) =>
        r.membership == Membership.join &&
        r.getState(EventTypes.RoomMember, botId)?.content['membership'] ==
            'join',
  );
  if (inRoom) return _botExists[botId] = true;
  try {
    await client
        .request(
          RequestType.GET,
          '/client/v3/profile/${Uri.encodeComponent(botId)}',
        )
        .timeout(const Duration(seconds: 5));
    return _botExists[botId] = true;
  } on MatrixException catch (e) {
    Logs().i('Bot $botId: ${e.errcode}');
    if (e.error == MatrixError.M_NOT_FOUND) {
      unawaited(_leaveDeadBotChats(client, botId));
      return _botExists[botId] = false;
    }
    return false;
  } catch (e) {
    Logs().w('Bot $botId nicht geprüft', e);
    return false;
  }
}

/// Räumt Chats weg, die die App mit einem Bot angelegt hat, den es nicht gibt
/// (er ist nur eingeladen, außer einem selbst ist niemand drin).
Future<void> _leaveDeadBotChats(Client client, String botId) async {
  for (final room in client.rooms.toList()) {
    if (room.membership != Membership.join) continue;
    final bot = room.getState(EventTypes.RoomMember, botId);
    if (bot?.content['membership'] != 'invite') continue;
    if (room.summary.mJoinedMemberCount != null &&
        room.summary.mJoinedMemberCount! > 1) {
      continue;
    }
    try {
      await room.leave();
      Logs().i('Chat mit $botId verlassen (Bot gibt es nicht): ${room.id}');
    } catch (e) {
      Logs().w('Chat mit $botId nicht verlassen', e);
    }
  }
}

/// Bot-Chats einer Bridge, in denen man selbst ist: höchstens zwei
/// Mitglieder, der Bot ist drin, kein Space und kein Portal (Räume mit
/// `m.bridge`, etwa ein TeamSpeak-Kanal ohne Geisternutzer). Nur dort nimmt
/// eine Bridge Befehle ohne Präfix an. Der Chat mit der neuesten Nachricht
/// zuerst: Verlassene Chats (auch wenn m.direct noch auf sie zeigt) zählen
/// nicht.
List<Room> bridgeBotChats(Client client, String botId) {
  // Räume, in die der Server Befehle abgelehnt hat ([_forbiddenBotRooms]).
  bool botJoined(Room r) {
    final membership = r
        .getState(EventTypes.RoomMember, botId)
        ?.content['membership'];
    // Mit lazy loading fehlt der Bot manchmal im lokalen Zustand; dann
    // reicht, dass der Server ihn als Mitglied nennt.
    if (membership != null) return membership == 'join';
    return r.summary.mHeroes?.contains(botId) ?? false;
  }

  return client.rooms
      .where(
        (r) =>
            r.membership == Membership.join &&
            !r.isSpace &&
            // Ein Raum, in den man nichts schreiben darf (M_FORBIDDEN,
            // user_level < send_level), nimmt keine Befehle an.
            r.canSendDefaultMessages &&
            !_forbiddenBotRooms.contains(r.id) &&
            !r.states.containsKey('m.bridge') &&
            !r.states.containsKey('uk.half-shot.bridge') &&
            (r.summary.mJoinedMemberCount ?? 0) <= 2 &&
            botJoined(r),
      )
      .toList()
    ..sort(
      (a, b) => (b.lastEvent?.originServerTs ?? DateTime(0)).compareTo(
        a.lastEvent?.originServerTs ?? DateTime(0),
      ),
    );
}

/// Der Direktchat mit dem Bot, sobald der Bot drin ist: Sonst bekäme er den
/// Schlüssel der verschlüsselten Nachricht nicht. Nimmt einen vorhandenen
/// Chat nur mit dem Bot (siehe [bridgeBotChats]), auch wenn er nicht als
/// m.direct markiert ist (etwa der aus der Anmeldung per QR); sonst legte
/// jeder Befehl einen neuen an.
Future<Room> _botDirectChat(Client client, String botId) async {
  var room = bridgeBotChats(client, botId).firstOrNull;
  if (room == null) {
    // Ohne Bridge auf dem Server gäbe es den Bot nicht; dann keinen Raum mit
    // einem Nutzer anlegen, den es nicht gibt.
    if (!await bridgeBotExists(client, botId)) {
      throw BridgeBotException(botId, notConfigured: true);
    }
    final roomId = await client.startDirectChat(UserId(botId));
    room = client.getRoomById(roomId)!;
  }
  final r = room;
  bool botJoined() =>
      r.getParticipants([Membership.join]).any((u) => u.id == botId);
  if (!botJoined()) {
    await client.onSync.stream
        .firstWhere((_) => botJoined())
        .timeout(const Duration(seconds: 30));
  }
  return r;
}

/// Ein Befehl an den Bot einer Bridge ging nicht raus: Der Bot fehlt auf dem
/// Server ([notConfigured]) oder der Befehl wurde nicht gesendet.
class BridgeBotException implements LocalizedError {
  final String botId;
  final bool notConfigured;

  const BridgeBotException(this.botId, {this.notConfigured = false});

  @override
  String message(L10n l10n) => notConfigured
      ? l10n.bridgeNotConfiguredFor(botId.localpart ?? botId)
      : l10n.bridgeCommandNotSent(botId);

  @override
  String toString() => notConfigured
      ? 'BridgeBotException: $botId not set up on the server'
      : 'BridgeBotException: command to $botId not sent';
}

/// Schickt [commands] nacheinander in den Direktchat mit dem Bot einer Bridge
/// und gibt die Raum-ID zurück. Legt den Chat an, falls es ihn noch nicht
/// gibt, und wartet, bis der Bot beigetreten ist: Sonst bekäme er den
/// Schlüssel der verschlüsselten Nachricht nicht. Vor jedem weiteren Befehl
/// wartet es auf die Antwort des Bots.
Future<String> sendBridgeCommands(
  Client client,
  String botLocalpart,
  List<String> commands,
) async {
  final botId = '@$botLocalpart:${client.userID!.domain}';
  final room = await _botDirectChat(client, botId);
  final roomId = room.id;
  for (var i = 0; i < commands.length; i++) {
    final isLast = i == commands.length - 1;
    final reply = isLast
        ? null
        : client.onTimelineEvent.stream
              .firstWhere(
                (e) =>
                    e.roomId == roomId &&
                    e.senderId == botId &&
                    {EventTypes.Message, EventTypes.Encrypted}.contains(e.type),
              )
              .timeout(const Duration(seconds: 20));
    await room.sendTextEvent(
      commands[i],
      parseMarkdown: false,
      parseCommands: false,
    );
    if (reply != null) await reply;
  }
  return roomId;
}
