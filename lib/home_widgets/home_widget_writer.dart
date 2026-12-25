import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/utils/notifications/notification_avatar_extension.dart';
import 'package:flutter/services.dart';
import 'package:matrix/matrix.dart';
import 'package:path/path.dart' as p;

import 'home_widget_builder.dart';
import 'home_widget_push.dart';

/// Schreibt Snapshot, Bilder und Logos in den Ordner der Widgets
/// (docs/HOME_WIDGETS.md, „Ablage“). Nicht gleichzeitig aufrufen; das regelt
/// `HomeWidgets`.
class HomeWidgetWriter {
  final Directory directory;

  /// Zeichnet die Widgets neu.
  final Future<void> Function() reload;

  /// Holt ein Bild; für Tests austauschbar.
  final Future<Uint8List?> Function(HomeWidgetAvatar avatar) loadAvatar;

  HomeWidgetWriter(
    this.directory, {
    required this.reload,
    this.loadAvatar = _download,
  });

  /// Auch ohne Änderung nach dieser Zeit neu schreiben, damit „Stand“ stimmt.
  static const maxAge = Duration(minutes: 15);

  /// Ein Bild, das sich nicht laden ließ, frühestens danach wieder versuchen.
  static const _retryAvatar = Duration(hours: 1);

  /// Nachträge, die niemandem mehr nützen.
  static const _maxPushAge = Duration(days: 1);

  String? _written;
  DateTime? _writtenAt;
  final _failedAvatars = <String, DateTime>{};

  File get _snapshot => File(p.join(directory.path, 'snapshot.json'));

  /// Was die Widgets auf dem iPhone selbst als gelesen erkannt haben. Mit jedem
  /// neuen Stand der App überholt.
  File get _reads => File(p.join(directory.path, 'reads.json'));
  Directory get _avatars => Directory(p.join(directory.path, 'avatars'));
  Directory get _logos => Directory(p.join(directory.path, 'logos'));
  Directory get _pushes => Directory(p.join(directory.path, 'pushes'));

  static Future<Uint8List?> _download(HomeWidgetAvatar avatar) async =>
      avatar.bytes ??
      await avatar.client.tryDownloadNotificationAvatar(avatar.mxc);

  /// Schreibt [snapshot] mit den schon vorhandenen Bildern, holt die
  /// fehlenden und schreibt dann noch einmal.
  Future<void> write(HomeWidgetSnapshot snapshot, {DateTime? now}) async {
    final at = now ?? DateTime.now();
    await _writeSnapshot(snapshot, at);
    if (await _loadAvatars(snapshot, at)) await _writeSnapshot(snapshot, at);
    await _pruneAvatars(snapshot);
  }

  Future<void> _writeSnapshot(HomeWidgetSnapshot snapshot, DateTime now) async {
    final json = snapshot.toJson(
      now: now,
      hasAvatar: (name) => File(p.join(_avatars.path, name)).existsSync(),
    );
    final droppedPushes = await _dropKnownPushes(json, now);
    final content = jsonEncode(_withoutClock(json));
    final writtenAt = _writtenAt;
    if (content == _written &&
        !droppedPushes &&
        writtenAt != null &&
        now.difference(writtenAt) < maxAge) {
      return;
    }
    await _copyLogos(json);
    await _replace(_snapshot, utf8.encode(jsonEncode(json)));
    if (await _reads.exists()) await _delete(_reads);
    _written = content;
    _writtenAt = now;
    await reload();
  }

  Future<Map<String, Object?>?> _stored() async {
    if (!await _snapshot.exists()) return null;
    try {
      final json = jsonDecode(await _snapshot.readAsString());
      return json is Map ? json.cast<String, Object?>() : null;
    } on FormatException catch (e, s) {
      Logs().w('Snapshot der Widgets unlesbar', e, s);
      return null;
    }
  }

  /// Der Abschnitt [key] aus der letzten Datei, etwa die Netze nach einem
  /// Neustart.
  Future<List<Map<String, Object?>>> storedList(String key) async => [
    for (final entry in (await _stored())?[key] as List? ?? const [])
      if (entry is Map) entry.cast<String, Object?>(),
  ];

  /// Trägt eine Nachricht aus einem Push in die Datei ein.
  Future<void> applyPush(HomeWidgetPush push) =>
      _patch((json) => applyHomeWidgetPushes(json, [push.allowedBy(json)]));

  /// Setzt gelesene Räume von [client] zurück.
  Future<void> applyRead(String client, bool Function(String roomId) isRead) =>
      _patch((json) => applyHomeWidgetRead(json, client, isRead));

  Future<void> _patch(
    Map<String, Object?> Function(Map<String, Object?> json) change,
  ) async {
    final json = await _stored();
    if (json == null) return;
    final changed = change(json);
    if (identical(changed, json)) return;
    await _replace(_snapshot, utf8.encode(jsonEncode(changed)));
    // Der nächste volle Stand muss auch dann in die Datei, wenn er dem
    // letzten gleicht.
    _written = null;
    await reload();
  }

  /// Ohne die Zeiten der Abfrage; sie allein sind keine Änderung. Am
  /// Spieltisch und im Haus ist `updatedAt` dagegen die letzte Änderung.
  static Map<String, Object?> _withoutClock(Map<String, Object?> json) {
    Object? without(Object? value, String key) =>
        value is Map ? ({...value}..remove(key)) : value;
    return {
      ...json,
      'generatedAt': null,
      'gaming': without(json['gaming'], 'updatedAt'),
      'networks': [
        for (final network in json['networks'] as List? ?? const [])
          without(network, 'checkedAt'),
      ],
    };
  }

  /// Daneben schreiben und umbenennen: Das Widget liest nie eine halbe Datei.
  Future<void> _replace(File file, List<int> bytes) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  }

  Future<bool> _loadAvatars(HomeWidgetSnapshot snapshot, DateTime now) async {
    final missing = [
      for (final MapEntry(key: name, value: avatar) in snapshot.avatars.entries)
        if (!File(p.join(_avatars.path, name)).existsSync() &&
            now.difference(_failedAvatars[name] ?? DateTime(0)) > _retryAvatar)
          (name, avatar),
    ];
    var any = false;
    // Acht auf einmal: beim ersten Mal sind es schnell fünfzig.
    for (var i = 0; i < missing.length; i += 8) {
      await Future.wait(
        missing.skip(i).take(8).map((entry) async {
          final (name, avatar) = entry;
          final bytes = await loadAvatar(avatar);
          if (bytes == null || bytes.isEmpty) {
            _failedAvatars[name] = now;
            return;
          }
          await _replace(File(p.join(_avatars.path, name)), bytes);
          any = true;
        }),
      );
    }
    return any;
  }

  Future<void> _pruneAvatars(HomeWidgetSnapshot snapshot) async {
    if (!await _avatars.exists()) return;
    await for (final file in _avatars.list()) {
      if (!snapshot.avatars.containsKey(p.basename(file.path))) {
        await _delete(file);
      }
    }
  }

  /// Die Logos der Netze aus den Assets der App; ein Widget kommt dort nicht
  /// heran.
  Future<void> _copyLogos(Map<String, Object?> json) async {
    final names = {
      for (final list in [json['chats'], json['people']])
        for (final row in list as List? ?? const [])
          if ((row as Map)['network'] case final String network) '$network.png',
      for (final network in json['networks'] as List? ?? const [])
        if ((network as Map)['logo'] case final String logo) logo,
    };
    for (final name in names) {
      final file = File(p.join(_logos.path, name));
      if (await file.exists()) continue;
      try {
        final data = await rootBundle.load('assets/networks/$name');
        await _replace(
          file,
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } catch (e, s) {
        Logs().w('Logo $name für die Widgets nicht kopiert', e, s);
      }
    }
  }

  /// Löscht Nachträge der Push-Erweiterung, die [json] schon enthält.
  Future<bool> _dropKnownPushes(Map<String, Object?> json, DateTime now) async {
    if (!await _pushes.exists()) return false;
    final known = <String, int>{
      for (final key in ['people', 'chats'])
        for (final row in json[key] as List? ?? const [])
          for (final id in (row as Map)['roomIds'] as List)
            '${row['client']}|$id': row['time'] as int,
    };
    var dropped = false;
    await for (final file in _pushes.list()) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      final push = await _readPush(file);
      final row = push == null ? null : known[push.roomKey];
      final keep =
          json['state'] == 'ready' &&
          push != null &&
          now.millisecondsSinceEpoch - push.time < _maxPushAge.inMilliseconds &&
          (row == null
              ? push.time > now.millisecondsSinceEpoch
              : push.time > row);
      if (keep) continue;
      await _delete(file);
      dropped = true;
    }
    return dropped;
  }

  Future<HomeWidgetPush?> _readPush(File file) async {
    try {
      return HomeWidgetPush.fromJson(jsonDecode(await file.readAsString()));
    } catch (e, s) {
      Logs().w('Nachtrag für die Widgets unlesbar', e, s);
      return null;
    }
  }

  Future<void> _delete(FileSystemEntity file) async {
    try {
      await file.delete(recursive: true);
    } on FileSystemException catch (e, s) {
      Logs().w('Datei der Widgets nicht gelöscht', e, s);
    }
  }
}
