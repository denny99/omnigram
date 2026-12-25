/// Nachträge aus Pushes in einen Snapshot einarbeiten, nach den Regeln in
/// docs/HOME_WIDGETS.md („Nachträge“). Auf dem iPhone macht das Widget
/// dasselbe in Swift (HomeWidgetStore.swift); beide prüft
/// test/fixtures/home_widgets/pushes_v1.json.
library;

import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/widgets/avatar.dart';

import 'home_widget_link.dart';

/// Eine neue Nachricht aus einem Push.
class HomeWidgetPush {
  final String client;
  final String roomId;
  final int time;
  final String? title;
  final String? preview;

  /// Geschriebenes, keine Stimme und kein Bild.
  final bool isText;

  /// Ein Angebot der Spielleitung (ForeignTable.offerEnd).
  final bool isOffer;

  const HomeWidgetPush({
    required this.client,
    required this.roomId,
    required this.time,
    this.title,
    this.preview,
    this.isText = false,
    this.isOffer = false,
  });

  static HomeWidgetPush? fromJson(Object? json) {
    if (json is! Map) return null;
    final client = json['client'];
    final roomId = json['roomId'];
    final time = json['time'];
    if (client is! String || roomId is! String || time is! int) return null;
    final title = json['title'];
    final preview = json['preview'];
    return HomeWidgetPush(
      client: client,
      roomId: roomId,
      time: time,
      title: title is String ? title : null,
      preview: preview is String ? preview : null,
      isText: json['text'] == true,
      isOffer: json['offer'] == true,
    );
  }

  String get roomKey => '$client|$roomId';

  bool _belongsTo(Map<String, Object?> row) =>
      row['client'] == client &&
      (row['roomIds'] as List? ?? const []).contains(roomId);

  /// Was der Datenschutz-Stand des Snapshots von diesem Nachtrag übrig lässt.
  /// Fehlt der Stand oder kennt der Snapshot den Raum nicht, keine Vorschau.
  HomeWidgetPush allowedBy(Map<String, Object?> snapshot) {
    final privacy = snapshot['privacy'];
    final row = _rows(snapshot['chats']).where(_belongsTo).firstOrNull;
    final previewAllowed =
        privacy == 'full' &&
        row != null &&
        !(row['noPreviewRooms'] as List? ?? const [null]).contains(roomId);
    return HomeWidgetPush(
      client: client,
      roomId: roomId,
      time: time,
      title: privacy == 'full' || privacy == 'names' ? title : null,
      preview: previewAllowed ? preview : null,
      isText: isText,
      isOffer: isOffer,
    );
  }
}

List<Map<String, Object?>> _rows(Object? list) => [
  for (final row in list as List? ?? const [])
    if (row is Map) Map<String, Object?>.from(row),
];

/// [snapshot] mit den [pushes], als neue Map. Unverändert, wenn keiner zählt.
Map<String, Object?> applyHomeWidgetPushes(
  Map<String, Object?> snapshot,
  Iterable<HomeWidgetPush> pushes,
) {
  if (snapshot['state'] != 'ready') return snapshot;
  final generatedAt = snapshot['generatedAt'] as int? ?? 0;
  final unread = Map<String, Object?>.from(
    snapshot['unread'] as Map? ?? const {},
  );
  final unreadRooms = {
    ...(unread['rooms'] as List? ?? const []).whereType<String>(),
  };
  var unreadChats = unread['chats'] as int? ?? 0;

  /// Arbeitet die Nachträge in eine Zeile ein; Schlüssel der Zählung ist die
  /// Zeit im Snapshot, nicht die eines anderen Nachtrags.
  Map<String, Object?>? updated(Map<String, Object?> row) {
    final since = row['time'] as int? ?? 0;
    final news = pushes.where((p) => p._belongsTo(row) && p.time > since);
    if (news.isEmpty) return null;
    final newest = news.reduce((a, b) => b.time > a.time ? b : a);
    return {
      ...row,
      'time': newest.time,
      'preview': newest.preview,
      'unread': (row['unread'] as int? ?? 0) + news.length,
    };
  }

  final chats = _rows(snapshot['chats']);
  final people = _rows(snapshot['people']);
  final known = [...chats, ...people];
  var changed = false;
  final nowUnread = <Map<String, Object?>>[];

  final newChats = <Map<String, Object?>>[];
  final listed = {for (final row in chats) row['id']};
  // Wer nur unter den Personen steht (lange nichts geschrieben), rückt mit
  // einer neuen Nachricht in die Chatliste.
  final unlisted = people.whereNot((row) => listed.contains(row['id']));
  for (final row in [...chats, ...unlisted]) {
    final next = updated(row);
    if (next != null || listed.contains(row['id'])) newChats.add(next ?? row);
    if (next == null) continue;
    changed = true;
    if ((row['unread'] as int? ?? 0) == 0) {
      if (row['muted'] != true) unreadChats++;
      nowUnread.add(row);
    }
    unreadRooms.addAll(
      (row['roomIds'] as List).map((id) => '${row['client']}|$id'),
    );
  }

  final strangers = <String, List<HomeWidgetPush>>{};
  for (final push in pushes) {
    if (push.time <= generatedAt || known.any(push._belongsTo)) continue;
    (strangers[push.roomKey] ??= []).add(push);
  }
  for (final MapEntry(key: roomKey, value: news) in strangers.entries) {
    changed = true;
    if (unreadRooms.add(roomKey)) unreadChats++;
    final newest = news.reduce((a, b) => b.time > a.time ? b : a);
    final title = newest.title;
    if (title == null) continue;
    newChats.add({
      'id': roomKey,
      'client': newest.client,
      'roomIds': [newest.roomId],
      'title': title,
      'preview': newest.preview,
      'noPreviewRooms': const <String>[],
      'time': newest.time,
      'unread': news.length,
      'mention': false,
      'muted': false,
      'favourite': false,
      'network': null,
      'filters': const <String>[],
      'avatar': null,
      'initials': avatarFallbackLetters(title),
      'tint': null,
      'url': HomeWidgetLink.roomId(newest.roomId, newest.client),
    });
  }

  Map<String, Object?> atTable(Map old) {
    final since = old['updatedAt'] as int? ?? 0;
    final news = pushes
        .where(
          (push) =>
              push.client == old['client'] &&
              push.roomId == old['roomId'] &&
              push.time > since,
        )
        .sortedBy<num>((push) => push.time);
    if (news.isEmpty) return Map<String, Object?>.from(old);
    changed = true;
    final next = {
      ...old.cast<String, Object?>(),
      'updatedAt': news.last.time,
      'unread': (old['unread'] as int? ?? 0) + news.length,
    };
    // Stimme und Bild gehören zu dem, was die Spielleitung davor schrieb.
    final texts = news.where((push) => push.isText);
    if (texts.lastOrNull case final last?) {
      next['offer'] = last.isOffer ? {'options': const <String>[]} : null;
    }
    final said = texts
        .where((push) => ForeignTable.hasPrefix(push.preview ?? ''))
        .lastOrNull;
    if (said != null) {
      final text = ForeignTable.strip(said.preview!);
      final line = (said.isOffer ? text.split(' 1. ').first : text).trim();
      if (!said.isOffer || !ForeignOffer.isOnlyName(line)) next['line'] = line;
    }
    return next;
  }

  final tables =
      [
        for (final table in snapshot['tables'] as List? ?? const [])
          if (table is Map) atTable(table),
      ].sorted((a, b) {
        return (b['updatedAt'] as int? ?? 0).compareTo(
          a['updatedAt'] as int? ?? 0,
        );
      });
  // Die Live-Anzeige endet eine Stunde nach der letzten Nachricht am Tisch.
  final live = snapshot['table'];

  final newPeople = [for (final row in people) updated(row) ?? row];
  if (!changed) return snapshot;

  // List.sort ist nicht stabil: bei gleicher Zeit zählt die alte Reihenfolge.
  final order = {for (final (i, row) in newChats.indexed) row['id']: i};
  newChats.sort((a, b) {
    final byTime = (b['time'] as int? ?? 0).compareTo(a['time'] as int? ?? 0);
    return byTime != 0 ? byTime : order[a['id']]!.compareTo(order[b['id']]!);
  });
  return {
    ...snapshot,
    'unread': {
      ...unread,
      'chats': unreadChats,
      'rooms': unreadRooms.toList()..sort(),
    },
    'chats': newChats,
    'people': newPeople,
    'spaces': _countInSpaces(snapshot, nowUnread, 1),
    'tables': tables,
    'table': live is Map ? atTable(live) : null,
  };
}

/// Die Kacheln der Spaces, in denen [rows] stehen, um [step] weiter gezählt.
List<Map<String, Object?>> _countInSpaces(
  Map<String, Object?> snapshot,
  Iterable<Map<String, Object?>> rows,
  int step,
) => [
  for (final space in _rows(snapshot['spaces']))
    {
      ...space,
      'unread': max(
        0,
        (space['unread'] as int? ?? 0) +
            step *
                rows
                    .where(
                      (row) => (row['filters'] as List? ?? const []).contains(
                        'space:${space['id']}',
                      ),
                    )
                    .length,
      ),
    },
];

/// [snapshot], nachdem auf einem anderen Gerät gelesen wurde. [isRead] sagt je
/// Raum von [client], ob er jetzt gelesen ist. Unverändert, wenn nichts dabei
/// ist.
Map<String, Object?> applyHomeWidgetRead(
  Map<String, Object?> snapshot,
  String client,
  bool Function(String roomId) isRead,
) {
  if (snapshot['state'] != 'ready') return snapshot;
  final unread = Map<String, Object?>.from(
    snapshot['unread'] as Map? ?? const {},
  );
  final before = (unread['rooms'] as List? ?? const []).whereType<String>();
  final prefix = '$client|';
  bool read(String key) =>
      key.startsWith(prefix) && isRead(key.substring(prefix.length));
  final after = before.whereNot(read).toList();
  if (after.length == before.length) return snapshot;

  // Eine Zeile ist gelesen, wenn keiner ihrer Räume mehr ungelesen ist.
  bool isDone(Map<String, Object?> row) =>
      (row['unread'] as int? ?? 0) > 0 &&
      row['client'] == client &&
      (row['roomIds'] as List).whereType<String>().every(isRead);
  Map<String, Object?> cleared(Map<String, Object?> row) =>
      isDone(row) ? {...row, 'unread': 0, 'mention': false} : row;

  final chats = _rows(snapshot['chats']);
  final rows = {
    for (final row in [..._rows(snapshot['people']), ...chats]) row['id']: row,
  }.values;
  final done = rows.where(isDone).toList();
  final inRows = {
    for (final row in rows)
      for (final id in row['roomIds'] as List) '${row['client']}|$id',
  };
  final others = before.where((key) => read(key) && !inRows.contains(key));
  final count =
      (unread['chats'] as int? ?? 0) -
      done
          .where((row) => row['muted'] != true || row['mention'] == true)
          .length -
      others.length;
  return {
    ...snapshot,
    'unread': {
      ...unread,
      'chats': after.isEmpty ? 0 : max(0, count),
      'mentions': after.isEmpty ? 0 : unread['mentions'],
      'rooms': after,
      'times': {...?unread['times'] as Map?}
        ..removeWhere((key, _) => read(key as String)),
    },
    'chats': chats.map(cleared).toList(),
    'people': _rows(snapshot['people']).map(cleared).toList(),
    'spaces': _countInSpaces(snapshot, done, -1),
    'tables': [
      for (final table in _rows(snapshot['tables']))
        table['client'] == client && isRead(table['roomId'] as String)
            ? {...table, 'unread': 0}
            : table,
    ],
  };
}
