import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/networks_page.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Ob eine Nummer aus dem Adressbuch bei WhatsApp oder Signal ist, und das
/// Anlegen eines neuen Chats mit ihr.
///
/// WhatsApp: Die Bridge legt für jeden Kontakt, den WhatsApp ihr meldet,
/// einen Nutzer `@whatsapp_<Nummer>` mit Profil an. Gibt es dieses Profil,
/// ist die Nummer bei WhatsApp; das prüft die App für das ganze Adressbuch.
/// Sonst, und für Signal (dessen Nutzer heißen nach ihrer UUID), fragt sie
/// die Bridge mit `resolve-identifier`, aber nur für die Person, deren Karte
/// offen ist.
class NetworkReach {
  NetworkReach._();

  static const _prefsKey = 'com.deltastone.chat.network_reach';

  /// Wie lange ein „nicht dabei“ gilt, bevor die App neu fragt.
  static const _negativeTtl = Duration(days: 7);

  /// Zählt hoch, wenn sich etwas geändert hat; Listen bauen dann neu.
  static final changed = ValueNotifier<int>(0);

  /// `<netz>:<Ziffern>` → dabei. Fehlt ein Schlüssel, ist er nicht geprüft.
  static final Map<String, bool> _known = {};
  static final Map<String, DateTime> _checkedAt = {};

  /// Was gerade bei einer Bridge nachgefragt wird.
  static final Set<String> _asking = {};
  static bool _loaded = false;
  static bool _scanning = false;

  /// Netze, deren Bridge Chats per Telefonnummer anlegt (`start-chat +…`).
  /// Ohne Bridge auf dem Server (kein Bot) fragt die App dort nicht.
  static const phoneNetworks = [
    ChatNetwork.whatsapp,
    ChatNetwork.signal,
    ChatNetwork.telegram,
  ];

  static String _key(ChatNetwork network, String digits) =>
      '${network.name}:$digits';

  /// Ob [digits] bei [network] ist: true, false oder null (unbekannt).
  static bool? reach(ChatNetwork network, String digits) =>
      _known[_key(network, digits)];

  /// Ob gerade nachgefragt wird.
  static bool isAsking(ChatNetwork network, String digits) =>
      _asking.contains(_key(network, digits));

  static bool _fresh(String key) {
    final known = _known[key];
    if (known == null) return false;
    if (known) return true;
    final at = _checkedAt[key];
    return at != null && DateTime.now().difference(at) < _negativeTtl;
  }

  static void _set(ChatNetwork network, String digits, bool value) {
    final key = _key(network, digits);
    _known[key] = value;
    _checkedAt[key] = DateTime.now();
  }

  /// Die Nummern einer Person, gekürzt auf Ziffern, ohne Doppelte; Handys
  /// (deutsche 015x/016x/017x) zuerst.
  static List<String> phoneDigits(ContactPerson person) {
    final all = {
      for (final phone in person.phones) ?normalizePhone(phone.value),
    }.toList();
    bool mobile(String d) => RegExp(r'^491[567]').hasMatch(d);
    all.sort((a, b) => (mobile(a) ? 0 : 1).compareTo(mobile(b) ? 0 : 1));
    return all;
  }

  /// Die erste Nummer der Person, die bei WhatsApp ist, wenn es noch keinen
  /// WhatsApp-Chat mit ihr gibt.
  static String? whatsAppWithoutChat(ContactPerson person) {
    if (person.networks.contains(ChatNetwork.whatsapp)) return null;
    return phoneDigits(
      person,
    ).firstWhereOrNull((d) => reach(ChatNetwork.whatsapp, d) == true);
  }

  static Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      map.forEach((key, value) {
        final entry = value as List<dynamic>;
        _known[key] = entry[0] as bool;
        _checkedAt[key] = DateTime.fromMillisecondsSinceEpoch(entry[1] as int);
      });
    } catch (e, s) {
      Logs().w('Netze der Kontakte nicht geladen', e, s);
    }
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode({
        for (final e in _known.entries)
          e.key: [e.value, _checkedAt[e.key]!.millisecondsSinceEpoch],
      }),
    );
  }

  /// Fragt für die Nummern der [people] ohne WhatsApp-Chat nach, ob es den
  /// WhatsApp-Nutzer der Bridge gibt. Höchstens vier Anfragen gleichzeitig.
  /// Ein „nein“ heißt hier nur „unbekannt“: Die Bridge kennt nicht jeden.
  static Future<void> scan(Client client, List<ContactPerson> people) async {
    await _load();
    if (_scanning) return;
    final todo = <String>{
      for (final person in people)
        if (!person.networks.contains(ChatNetwork.whatsapp))
          for (final digits in phoneDigits(person))
            if (reach(ChatNetwork.whatsapp, digits) != true &&
                !_ghostChecked.contains(digits))
              digits,
    }.toList();
    if (todo.isEmpty) {
      changed.value++;
      return;
    }
    _scanning = true;
    final domain = client.userID!.domain;
    var found = 0;
    try {
      var next = 0;
      Future<void> worker() async {
        while (next < todo.length) {
          final digits = todo[next++];
          try {
            await client.getUserProfile(
              '@whatsapp_$digits:$domain',
              maxCacheAge: const Duration(days: 7),
            );
            _set(ChatNetwork.whatsapp, digits, true);
            found++;
          } on MatrixException catch (e) {
            if (e.error == MatrixError.M_NOT_FOUND) _ghostChecked.add(digits);
          } catch (_) {
            // Netzfehler: beim nächsten Mal wieder fragen.
          }
        }
      }

      await Future.wait([for (var i = 0; i < 4; i++) worker()]);
      await _save();
    } finally {
      _scanning = false;
    }
    Logs().i('WhatsApp-Kontakte: ${todo.length} Nummern, $found bei WhatsApp');
    changed.value++;
  }

  /// Nummern ohne WhatsApp-Nutzer der Bridge, in dieser Sitzung.
  static final Set<String> _ghostChecked = {};

  /// Fragt die Bridges für die Nummern von [person] nach, mit denen es noch
  /// keinen Chat gibt (`resolve-identifier`), eine Frage nach der anderen.
  static Future<void> resolvePerson(Client client, ContactPerson person) async {
    // Ohne Nummer gibt es nichts zu fragen, ohne Anmeldung niemanden.
    final digits = phoneDigits(person);
    if (digits.isEmpty || client.userID == null) return;
    await _load();
    for (final network in NetworkReach.phoneNetworks) {
      if (person.networks.contains(network)) continue;
      final bot = _botLocalpart(network)!;
      if (!await bridgeBotExists(client, '@$bot:${client.userID!.domain}')) {
        continue;
      }
      // Ist eine Nummer schon als dabei bekannt, reicht das.
      if (digits.any((d) => reach(network, d) == true)) continue;
      for (final d in digits) {
        final key = _key(network, d);
        if (_fresh(key) || _asking.contains(key)) continue;
        _asking.add(key);
        changed.value++;
        try {
          final reply = await _botCommand(
            client,
            network,
            'resolve-identifier +$d',
          );
          final found = reply.trimLeft().startsWith('Found');
          if (found || _isNotThere(reply)) {
            _set(network, d, found);
            await _save();
          } else {
            Logs().w('${network.label} +$d: ${reply.split('\n').first}');
          }
        } catch (e, s) {
          Logs().w('${network.label} +$d nicht geprüft', e, s);
        } finally {
          _asking.remove(key);
          changed.value++;
        }
        if (reach(network, d) == true) break;
      }
    }
  }
}

/// Der Bot der Bridge für [network], wenn sie Chats per Nummer anlegt.
String? _botLocalpart(ChatNetwork network) => switch (network) {
  ChatNetwork.whatsapp => 'whatsappbot',
  ChatNetwork.signal => 'signalbot',
  ChatNetwork.telegram => 'telegrambot',
  ChatNetwork.steam => 'steambot',
  _ => null,
};

/// Befehle an denselben Bot nacheinander: Sonst hielte jeder die erste
/// Antwort für seine.
final Map<String, Future<void>> _botQueue = {};

Future<String> _botCommand(
  Client client,
  ChatNetwork network,
  String command, {
  Duration timeout = const Duration(seconds: 30),
}) {
  final bot = _botLocalpart(network);
  if (bot == null) {
    throw NoChatByNumberException(network);
  }
  final previous = _botQueue[bot] ?? Future.value();
  final result = previous.then(
    (_) => bridgeCommandReply(client, bot, command, timeout: timeout),
  );
  _botQueue[bot] = result.then((_) {}, onError: (_) {});
  return result;
}

/// Ob die Antwort der Bridge heißt, dass es die Nummer dort nicht gibt.
bool _isNotThere(String reply) {
  final r = reply.toLowerCase();
  return r.contains('not found') ||
      r.contains('not on whatsapp') ||
      r.contains('not registered') ||
      (r.contains('failed to resolve identifier') && r.contains(' not '));
}

/// Das Netz kennt die Nummer nicht.
class NotOnNetworkException implements LocalizedError {
  final ChatNetwork network;
  final String digits;

  const NotOnNetworkException(this.network, this.digits);

  @override
  String message(L10n l10n) =>
      l10n.contactsNotOnNetwork(digits, network.displayName(l10n));

  @override
  String toString() => '+$digits is not on ${network.label}.';
}

/// Für das Netz gibt es keinen Bot, der Chats per Nummer anlegt.
class NoChatByNumberException implements LocalizedError {
  final ChatNetwork network;

  const NoChatByNumberException(this.network);

  @override
  String message(L10n l10n) =>
      l10n.contactsNoChatByNumber(network.displayName(l10n));

  @override
  String toString() => '${network.label}: no chat by number';
}

final _matrixToRoom = RegExp(r'matrix\.to/#/((?:!|%21)[^)\s"<>?]+)');

/// Die Raum-ID aus der Antwort der Bridge auf `start-chat`, also aus dem
/// matrix.to-Link auf den Chat („Created chat with … at [Name](https://matrix.to/#/!…)“).
@visibleForTesting
String? roomIdFromStartChatReply(String reply) {
  final match = _matrixToRoom.firstMatch(reply);
  if (match == null) return null;
  return Uri.decodeComponent(match.group(1)!);
}

/// Legt über die Bridge einen Chat mit der Nummer [digits] (nur Ziffern, mit
/// Ländervorwahl) an, tritt ihm bei und gibt die Raum-ID zurück. Gab es den
/// Chat schon, kommt dessen ID.
Future<String> startNetworkChat(
  Client client,
  ChatNetwork network,
  String digits,
) async {
  final String roomId;
  try {
    roomId = await startBridgeChat(client, network, '+$digits');
  } on _NotThere {
    NetworkReach._set(network, digits, false);
    unawaited(NetworkReach._save());
    NetworkReach.changed.value++;
    throw NotOnNetworkException(network, digits);
  }
  NetworkReach._set(network, digits, true);
  unawaited(NetworkReach._save());
  return roomId;
}

class _NotThere implements Exception {
  @override
  String toString() => 'The network does not know this contact.';
}

/// `start-chat <identifier>` beim Bot von [network]: legt den Chat an, tritt
/// ihm bei und gibt die Raum-ID zurück. Gab es den Chat schon, kommt dessen ID.
Future<String> startBridgeChat(
  Client client,
  ChatNetwork network,
  String identifier,
) async {
  final reply = await _botCommand(
    client,
    network,
    'start-chat $identifier',
    timeout: const Duration(seconds: 60),
  );
  final roomId = roomIdFromStartChatReply(reply);
  if (roomId == null) {
    if (_isNotThere(reply)) throw _NotThere();
    throw Exception(reply.split('\n').first);
  }
  // Die Bridge lädt einen in den neuen Chat ein (oder tritt per
  // Double-Puppeting selbst bei); beides abwarten, eine Einladung annehmen.
  var room = client.getRoomById(RoomId(roomId));
  if (room == null) {
    await client
        .waitForRoomInSync(RoomId(roomId), join: true, invite: true)
        .timeout(const Duration(seconds: 30));
    room = client.getRoomById(RoomId(roomId));
  }
  if (room != null && room.membership == Membership.invite) {
    await room.join();
  }
  return roomId;
}
