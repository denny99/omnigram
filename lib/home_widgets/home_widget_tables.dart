import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:matrix/matrix.dart';

import 'home_widget_builder.dart';
import 'home_widget_link.dart';

/// Die Spieltische im Snapshot (docs/HOME_WIDGETS.md, „Spieltisch“), zwei
/// Arten: der eigene Raum der D&D-Bridge mit Werten und wer dran ist
/// (`stage`), und eine Runde in der Gruppe eines anderen Netzes, von der es
/// nur gibt, was dort geschrieben steht (`chat`, siehe [ForeignTable]).

/// So viele Tische stehen drin, die neuesten.
const _maxTables = 8;
const _maxHeroes = 8;

/// So viele Gruppen werden darauf angesehen, ob dort gespielt wird.
const _maxCandidates = 60;

/// Was aus dem Verlauf einer Gruppe hervorgeht, in der gespielt wird.
class HomeWidgetChatTable {
  final Room room;

  /// Titel des neuesten Szenenbilds.
  final String? scene;

  /// Das Letzte, was die Spielleitung schrieb; bei einem Angebot die Frage.
  final String? line;

  /// Ein Angebot, auf das noch niemand geantwortet hat.
  final ForeignOffer? offer;

  const HomeWidgetChatTable(this.room, {this.scene, this.line, this.offer});

  /// Liest den Tisch aus [events] (neueste zuerst). Bei einem Szenenbild ohne
  /// Titel gibt es keine Szene.
  factory HomeWidgetChatTable.of(Room room, List<Event> events) {
    final scene = ForeignTable.latestScene(events)?.title.trim() ?? '';
    final offer = ForeignTable.openOffer(events)?.offer;
    final line = events
        .map(ForeignTable.textOf)
        .nonNulls
        // Ein Angebot ohne die Liste der Möglichkeiten.
        .map((text) => ForeignOffer.parse(text)?.question ?? text)
        .firstWhereOrNull((text) => !ForeignOffer.isOnlyName(text));
    return HomeWidgetChatTable(
      room,
      scene: scene.isEmpty ? null : scene,
      line: line,
      offer: offer,
    );
  }
}

/// Sucht die Gruppen, in denen gespielt wird, und merkt sich je Raum das
/// Ergebnis bis zur nächsten Nachricht.
class HomeWidgetChatTables {
  final _known = <String, (String, HomeWidgetChatTable?)>{};

  Future<List<HomeWidgetChatTable>> load(Client client) async {
    final gameMaster = '@dndstudio_gm:${client.userID!.domain}';
    // Beim Lesen läuft der Sync weiter: `lastEvent` kann danach fehlen.
    final groups = [
      for (final room in client.rooms)
        if (room.membership == Membership.join &&
            !room.isSpace &&
            !room.isDirectChat &&
            !isArchived(room) &&
            !isPresentationRoom(room))
          if (room.lastEvent case final last?) (room: room, last: last),
    ].sortedBy((g) => g.last.originServerTs).reversed.take(_maxCandidates);
    final tables = <HomeWidgetChatTable>[];
    for (final (:room, last: Event(eventId: last)) in groups) {
      final key = '${client.clientName}|${room.id}';
      var known = _known[key];
      if (known?.$1 != last) {
        known = _known[key] = (last, await _read(room, gameMaster));
      }
      if (known?.$2 case final table?) tables.add(table);
    }
    return tables;
  }

  /// Die Spielleitung ist Mitglied (eigener Server), oder man erkennt sie am
  /// Verlauf (weitergeleitete Kopie auf einem anderen).
  Future<HomeWidgetChatTable?> _read(Room room, String gameMaster) async {
    final member = await room.requestUser(
      UserId(gameMaster),
      ignoreErrors: true,
      requestState: false,
      requestProfile: false,
    );
    final isMember = member?.membership == Membership.join;
    final events = await room.client.database.getEventList(
      room,
      // In einer lebhaften Runde liegt das Letzte der Spielleitung weit zurück.
      limit: isMember ? 200 : 40,
    );
    if (!isMember && !ForeignTable.isTable(room, events)) return null;
    // Sonst ist der Timer selbstlöschender Nachrichten unbekannt, und es gäbe
    // keinen Text (homeWidgetMayPreview).
    await room.postLoad();
    return HomeWidgetChatTable.of(room, events);
  }
}

int _time(Room room) =>
    room.lastEvent?.originServerTs.millisecondsSinceEpoch ?? 0;

Map<String, Object?> _base(Room room, L10n l10n, String kind) => {
  'title': room.getDisplayNameWithoutBots(MatrixLocals(l10n)),
  'kind': kind,
  'client': room.client.clientName,
  'roomId': room.id,
  'url': HomeWidgetLink.room(room),
  'updatedAt': _time(room),
  'unread': countsAsUnreadChat(room) ? max(1, room.notificationCount) : 0,
};

/// Alle Tische, der mit der neuesten Nachricht zuerst. Ohne [withText] fehlt,
/// was geschrieben wurde.
List<Map<String, Object?>> homeWidgetTables(
  List<HomeWidgetAccount> accounts,
  List<HomeWidgetChatTable> chatTables,
  L10n l10n, {
  required bool withText,
}) =>
    [
          for (final (:client, index: _) in accounts)
            for (final room in client.rooms)
              if (room.membership == Membership.join &&
                  room.lastEvent != null &&
                  !isArchived(room) &&
                  isPresentationRoom(room))
                _stageTable(room, l10n),
          for (final table in chatTables)
            _chatTable(
              table,
              l10n,
              withText: withText && homeWidgetMayPreview(table.room),
            ),
        ]
        .sorted((a, b) {
          return (b['updatedAt'] as int).compareTo(a['updatedAt'] as int);
        })
        .take(_maxTables)
        .toList();

Map<String, Object?> _chatTable(
  HomeWidgetChatTable table,
  L10n l10n, {
  required bool withText,
}) {
  final offer = table.offer;
  return {
    ..._base(table.room, l10n, 'chat'),
    'paused': false,
    'doing': '',
    'spotlight': null,
    'heroes': const <Object>[],
    'scene': withText ? _short(table.scene) : null,
    'line': withText ? _short(table.line) : null,
    // Dass ein Angebot wartet, ist kein Text; die Möglichkeiten sind es.
    'offer': offer == null
        ? null
        : {
            'options': [
              if (withText)
                for (final option in offer.options) ?_short(option),
            ],
          },
  };
}

Map<String, Object?> _stageTable(Room room, L10n l10n) {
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
    ..._base(room, l10n, 'stage'),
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
    'scene': null,
    'line': null,
    'offer': null,
  };
}

/// Eine Zeile, ohne Hervorhebungen, höchstens 160 Zeichen.
String? _short(String? text) {
  final line = text
      ?.replaceAll('**', '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (line == null || line.isEmpty) return null;
  return line.length <= 160 ? line : '${line.substring(0, 159).trimRight()}…';
}
