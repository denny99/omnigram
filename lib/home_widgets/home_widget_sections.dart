import 'package:collection/collection.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/bridge_status.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/networks/teamspeak_join_button.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:matrix/matrix.dart';

import 'home_widget_builder.dart';
import 'home_widget_link.dart';

/// Abschnitte des Snapshots, die aus den Bridges kommen: wer spielt, wer im
/// TeamSpeak ist, der Spieltisch, das Haus und die Netze
/// (docs/HOME_WIDGETS.md).

/// State-Events, die die Bridges nur für die Widgets setzen. Sie stehen in
/// `importantStateEvents` (ClientManager), sonst lüde das SDK sie erst beim
/// Öffnen des Chats.
abstract final class HomeWidgetStateTypes {
  static const home = 'com.deltastone.zuhause.status';
  static const teamspeakClients = 'com.deltastone.teamspeak.clients';

  /// Nur Typen, die es vorher nicht gab: Einen schon gespeicherten Typ fände
  /// das SDK nicht mehr, bis die Bridge ihn neu setzt.
  static const all = {home, teamspeakClients};
}

/// So viele Steam-Chats stehen drin; das iPhone fragt jeden einzeln ab.
const _maxFriends = 20;
const _maxHeroes = 8;

/// Räume, deren Zustand ein Abschnitt braucht, die das SDK aber noch nicht
/// aus der Datenbank geladen hat: das Spiel (Thema des Steam-Chats), der
/// Spieltisch, das Postfach eines Mail-Chats und der Beitreten-Link eines
/// TeamSpeak-Kanals.
List<Room> homeWidgetRoomsToLoad(Client client) {
  Iterable<Room> newest(Iterable<Room> rooms, int count) => rooms
      .where((r) => r.lastEvent != null)
      .sorted(
        (a, b) =>
            b.lastEvent!.originServerTs.compareTo(a.lastEvent!.originServerTs),
      )
      .take(count);
  final joined = client.rooms
      .where((r) => r.membership == Membership.join && !r.isSpace)
      .toList();
  return {
    ...newest(joined.where(_isSteamChat), _maxFriends),
    ...newest(joined.where(isEmailRoom), 60),
    ...newest(joined.where(isPresentationRoom), 1),
    ...joined.where(
      (r) => r.getState(HomeWidgetStateTypes.teamspeakClients) != null,
    ),
  }.where((r) => r.partial).toList();
}

bool _isSteamChat(Room room) =>
    room.directChatMatrixID?.startsWith('@steam_') ?? false;

/// Inhalt des State-Events [type], nur wenn ihn der Bot der Bridge gesetzt
/// hat: Sonst könnte jeder im Raum den Widgets etwas unterschieben (Muster:
/// `teamspeakJoinUri`).
Map<String, Object?>? _fromBot(Room room, String type, String bot) {
  final state = room.getState(type);
  if (state == null || !state.senderId.startsWith('@$bot:')) return null;
  return state.content;
}

List<String> _strings(Object? value) => value is List
    ? value.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
    : const [];

/// Matrix verbietet Kommazahlen in Events, Temperaturen kommen als Text.
num? _number(Object? value) => switch (value) {
  num() => value.isFinite ? value : null,
  String() => num.tryParse(value),
  _ => null,
};

Map<String, Object?>? homeWidgetGaming(
  List<HomeWidgetAccount> accounts,
  L10n l10n,
  DateTime now,
  String? Function(HomeWidgetAvatar) avatar,
) {
  final friends = <(bool, DateTime, Map<String, Object?>)>[];
  final voice = <Map<String, Object?>>[];
  for (final (:client, :index) in accounts) {
    for (final room in client.rooms) {
      if (room.membership != Membership.join) continue;
      if (_isSteamChat(room)) {
        final person = index.byRoomId[room.id]?.person;
        final title =
            person?.name ?? room.getDisplayNameWithoutBots(MatrixLocals(l10n));
        // Die Bridge schreibt das laufende Spiel in das Thema des Chats.
        final game = room.topic.trim();
        friends.add((
          game.isNotEmpty,
          room.lastEvent?.originServerTs ?? DateTime(0),
          {
            'title': title,
            'game': game.isEmpty ? null : game,
            'client': client.clientName,
            'roomId': room.id,
            'avatar': avatar(
              HomeWidgetAvatar(
                client,
                bytes: person?.thumbnail,
                mxc: person?.avatarUrl ?? room.avatar,
              ),
            ),
            ...homeWidgetLetters(title),
            'url': HomeWidgetLink.room(room),
          },
        ));
      }
      final people = _strings(
        _fromBot(
          room,
          HomeWidgetStateTypes.teamspeakClients,
          'teamspeakbot',
        )?['clients'],
      );
      if (people.isEmpty) continue;
      voice.add({
        'title': room.getDisplayNameWithoutBots(MatrixLocals(l10n)),
        'people': people,
        'client': client.clientName,
        'roomId': room.id,
        'url': HomeWidgetLink.room(room),
        'joinUrl': teamspeakJoinUri(room)?.toString(),
      });
    }
  }
  if (friends.isEmpty && voice.isEmpty) return null;
  return {
    'updatedAt': now.millisecondsSinceEpoch,
    'friends': friends
        .sorted((a, b) {
          if (a.$1 != b.$1) return a.$1 ? -1 : 1;
          return b.$2.compareTo(a.$2);
        })
        .take(_maxFriends)
        .map((f) => f.$3)
        .toList(),
    'voice': voice,
  };
}

/// Der Präsentationsraum mit der neuesten Nachricht.
Map<String, Object?>? homeWidgetTable(
  List<HomeWidgetAccount> accounts,
  L10n l10n,
) {
  final room = accounts
      .expand((a) => a.client.rooms)
      .where((r) => r.membership == Membership.join && r.lastEvent != null)
      .where(isPresentationRoom)
      .sortedBy((r) => r.lastEvent!.originServerTs)
      .lastOrNull;
  if (room == null) return null;
  Map<String, Object?> state(String type) {
    final state = room.getState(type);
    return state != null && isPresenter(room, state.senderId)
        ? state.content
        : const {};
  }

  final table = state(PresentationTypes.table);
  final spotlight = Spotlight.fromContent(state(PresentationTypes.spotlight));
  final entries = StatusEntries.fromContent(state(PresentationTypes.status));
  final doing = table['doing'];
  return {
    'title': room.getDisplayNameWithoutBots(MatrixLocals(l10n)),
    'client': room.client.clientName,
    'roomId': room.id,
    'url': HomeWidgetLink.room(room),
    'updatedAt': room.lastEvent!.originServerTs.millisecondsSinceEpoch,
    'paused': table['paused'] == true,
    'doing': doing is String ? doing : '',
    'spotlight': spotlight.isEmpty
        ? null
        : {'who': spotlight.who, 'ask': spotlight.ask},
    'heroes': [
      // Die Helden vor den Gegnern.
      for (final hero in [
        ...entries.entries.whereNot((e) => e.foe),
        ...entries.entries.where((e) => e.foe),
      ].take(_maxHeroes))
        {
          'name': hero.name,
          'foe': hero.foe,
          'values': [
            for (final MapEntry(key: label, :value) in hero.values.entries)
              {
                'label': label,
                'value': value,
                'low':
                    StatusEntry.lifeLabels.contains(
                      label.trim().toLowerCase(),
                    ) &&
                    StatusEntry.lifeIsLow(value),
              },
          ],
          'conditions': hero.conditions,
        },
    ],
  };
}

/// Der Chat „Zuhause“ (Assist) mit dem Hausstatus und die letzte Meldung aus
/// dem Chat „Server“. Ohne [withText] fehlt der Text der Meldung.
Map<String, Object?>? homeWidgetHome(
  List<HomeWidgetAccount> accounts, {
  required bool withText,
}) {
  Room? chat(String ghost) => accounts
      .expand((a) => a.client.rooms)
      .where((r) => r.membership == Membership.join)
      .firstWhereOrNull(
        (r) => r.directChatMatrixID?.startsWith('@zuhause_$ghost:') ?? false,
      );
  // Kennungen der Chats in der Bridge (handler.go, PortalHaus/PortalServer).
  final house = chat('haus');
  final server = chat('server');
  if (house == null && server == null) return null;

  final status = house == null
      ? null
      : _fromBot(house, HomeWidgetStateTypes.home, 'zuhausebot');
  final climate = status?['climate'];
  final notice = server?.lastEvent;
  final text = notice?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  return {
    'url': HomeWidgetLink.room((house ?? server)!),
    'notice':
        server == null ||
            notice == null ||
            notice.type != EventTypes.Message ||
            notice.senderId == server.client.userID ||
            text.isEmpty
        ? null
        : {
            'text': withText && homeWidgetMayPreview(server) ? text : null,
            'time': notice.originServerTs.millisecondsSinceEpoch,
            'url': HomeWidgetLink.room(server),
          },
    'status': status == null
        ? null
        : {
            'updatedAt': _number(status['updated'])?.toInt(),
            'pvWatts': _number(status['pv_watts']),
            'batteryPercent': _number(status['battery_percent']),
            'lightsOn': _strings(status['lights_on']),
            'coversOpen': _strings(status['covers_open']),
            'climate': [
              for (final room in climate is List ? climate : const [])
                if (room is Map && room['name'] is String)
                  {
                    'name': room['name'],
                    'current': _number(room['current']),
                    'target': _number(room['target']),
                  },
            ],
            'exposed': _strings(status['exposed']),
          },
  };
}

/// Ein Netz für das Widget; null, wenn man es gar nicht nutzt.
Map<String, Object?>? homeWidgetNetwork(
  NetworkOverview overview,
  Client client,
  L10n l10n,
) {
  final spec = overview.spec;
  final failed = overview.error != null || overview.unreadReply != null;
  if (overview.notConfigured || (overview.accounts.isEmpty && !failed)) {
    return null;
  }
  final state = switch (overview.health) {
    _ when overview.accounts.isEmpty => 'unknown',
    BridgeHealth.ok || BridgeHealth.pending => 'connected',
    BridgeHealth.warning || BridgeHealth.error => 'disconnected',
    BridgeHealth.unknown => 'unknown',
  };
  return {
    'id': spec.asset,
    'title': spec.displayName(l10n),
    'logo': '${spec.asset}.png',
    'client': client.clientName,
    'state': state,
    'checkedAt': overview.checkedAt?.millisecondsSinceEpoch,
    'slug': spec.slug,
  };
}
