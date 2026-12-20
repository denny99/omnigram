import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/stream_extension.dart';
import 'package:matrix/matrix.dart';

/// Repariert Vorschauen in der Chatliste, nach denen falsch sortiert würde.
///
/// - Platzhalter („Lade … Bitte warten.“): Das SDK setzt ihn, wenn der Sync
///   für einen Raum nicht alle neuen Nachrichten mitliefert, und lädt die
///   letzte Nachricht dann vom Server. Wird die App vorher beendet (auf dem
///   iPhone ständig), steht der Platzhalter in der Datenbank und wird erst
///   wieder geladen, wenn in dem Raum etwas Neues kommt oder man ihn öffnet.
/// - Bearbeitungen: Das SDK nimmt auch eine Bearbeitung als letzte Nachricht
///   und sortiert nach ihrem Zeitpunkt. Bridges bearbeiten alte Nachrichten
///   nachträglich (WhatsApp lädt Medien aus dem Verlauf nach), der Chat stünde
///   dann mit der Zeit des Abgleichs oben. Vorschau wird die neueste Nachricht,
///   die keine Bearbeitung ist; ist das die bearbeitete, mit deren neuem Inhalt.
/// - Versteckte Ereignisse: „Chat geöffnet“ (`com.deltastone.viewing_chat`)
///   und alte technische Hinweise der Mail-Bridge
///   ([IsStateExtension.isHiddenBridgeNotice])
///   ist verschlüsselt und zählt für das SDK deshalb als Nachricht. Vorschau
///   wird die Nachricht davor. Ebenso alles, was entschlüsselt keine Nachricht
///   ist (Reaktionen, Lesebestätigungen des Double-Puppets …): Kommt der
///   Schlüssel erst nach dem Sync, setzt das SDK das entschlüsselte Ereignis
///   ohne Typprüfung als Vorschau.
/// - Nicht entschlüsselbare Ereignisse („Nachricht konnte nicht entschlüsselt
///   werden“): Nach [undecryptableGrace] wird die neueste lesbare Nachricht
///   davor die Vorschau. Die übersprungenen Sitzungen stehen in ihrem
///   `unsigned`; kommt für eine davon später der Schlüssel
///   (`Room.onSessionKeyReceived`), wird neu gesucht.
///
/// Läuft beim Start und nach jedem Sync, höchstens acht Räume auf einmal.
class StaleLastEvents {
  StaleLastEvents._();

  static final _inFlight = <String>{};
  static final _watching = <Client>{};
  static const _maxParallel = 8;

  /// Vorschauen, die in diesem Lauf schon ersetzt werden sollten (auch
  /// erfolglos), damit ein Fehler keine Schleife auslöst.
  static final _tried = <String>{};

  /// Räume, deren `onSessionKeyReceived` schon beobachtet wird.
  static final _keyListened = Expando<bool>();

  /// So lange darf ein nicht entschlüsseltes Ereignis Vorschau bleiben: Meist
  /// kommt der Schlüssel kurz danach, dann entschlüsselt das SDK es selbst.
  static const undecryptableGrace = Duration(seconds: 20);

  /// Steht in `unsigned` einer Bearbeitung, die schon die Zeit der
  /// bearbeiteten Nachricht trägt; überlebt das Speichern in der Datenbank.
  static const _retimedKey = 'com.deltastone.retimed';

  /// Steht in `unsigned` einer Ersatz-Vorschau, vor der nicht entschlüsselte
  /// Ereignisse übersprungen wurden: `until` (Zeit des obersten übersprungenen
  /// Ereignisses, ms) und `sessions` (deren Megolm-Sitzungen).
  static const _skippedKey = 'com.deltastone.preview_skipped';

  /// Wie viele Nachrichten vor einer Bearbeitung nach der neuesten echten
  /// Nachricht gesucht wird.
  static const _searchLimit = 50;

  /// Höchstens so viele Seiten vom Server (je [_searchLimit] Ereignisse).
  static const _maxPages = 6;

  /// Ob [event] der Platzhalter des SDK ist.
  static bool isPlaceholder(Event? event) =>
      event?.type == EventTypes.refreshingLastEvent;

  static bool _isEdit(Map<String, Object?> content) =>
      content.tryGetMap<String, Object?>('m.relates_to')?['rel_type'] ==
      RelationshipTypes.edit;

  /// Ereignisse ohne Inhalt für Menschen, die nie Vorschau sein sollen.
  static const hiddenPreviewTypes = {'com.deltastone.viewing_chat'};

  /// Was [event] als Vorschau taugt; [previewTypes] sind die Typen, die das
  /// SDK als Vorschau nimmt (`Client.roomPreviewLastEvents`).
  static PreviewKind previewKind(Event? event, Set<String> previewTypes) {
    if (event == null) return PreviewKind.none;
    if (isPlaceholder(event)) return PreviewKind.placeholder;
    if (event.type == EventTypes.Encrypted) return PreviewKind.undecryptable;
    if (hiddenPreviewTypes.contains(event.type) ||
        // Messenger (Präsentationsmodus): Bühne und Vorschläge
        isHiddenPresentationType(event.type) ||
        !previewTypes.contains(event.type) ||
        event.isHiddenBridgeNotice) {
      return PreviewKind.hidden;
    }
    return PreviewKind.readable;
  }

  static PreviewKind _kindOf(Event? event) =>
      previewKind(event, event?.room.client.roomPreviewLastEvents ?? const {});

  /// Ob [event] nie als Vorschau erscheinen soll (ein Chat ohne echte
  /// Nachricht behält es, weil es nichts davor gibt).
  static bool isHiddenPreview(Event? event) =>
      _kindOf(event) == PreviewKind.hidden;

  /// Ob [event] (noch) nicht entschlüsselt ist; die Zeile zeigt „…“, bis der
  /// Schlüssel kommt oder eine ältere Nachricht Vorschau wird.
  static bool isUndecryptable(Event? event) =>
      _kindOf(event) == PreviewKind.undecryptable;

  /// Ob die Zeile für [event] „Noch keine Nachrichten“ zeigen würde.
  static bool showsNoMessage(Event? event) {
    final kind = _kindOf(event);
    return kind == PreviewKind.none || kind == PreviewKind.hidden;
  }

  /// Ob [event] als Vorschau taugt: lesbar und keine Bearbeitung.
  static bool isUsablePreview(Event event, Set<String> previewTypes) =>
      previewKind(event, previewTypes) == PreviewKind.readable &&
      !_isEdit(event.content);

  /// Die neueste brauchbare Vorschau aus [newestFirst] (schon entschlüsselt,
  /// neueste zuerst), die nicht nach [notAfter] liegt.
  static Event? newestUsable(
    Iterable<Event> newestFirst,
    Set<String> previewTypes, {
    required DateTime notAfter,
  }) => newestFirst.firstWhereOrNull(
    (e) =>
        !e.originServerTs.isAfter(notAfter) && isUsablePreview(e, previewTypes),
  );

  /// Ob die Vorschau [event] ersetzt werden soll; [now] für Tests.
  static bool needsReplacement(
    Event? event,
    Set<String> previewTypes, {
    DateTime? now,
  }) {
    if (event == null || event.unsigned?[_retimedKey] == true) return false;
    if (_isEdit(event.content)) return true;
    return switch (previewKind(event, previewTypes)) {
      PreviewKind.hidden => true,
      PreviewKind.undecryptable =>
        (now ?? DateTime.now()).difference(event.originServerTs) >=
            undecryptableGrace,
      _ => false,
    };
  }

  static bool _needsRetime(Event? event) =>
      event != null &&
      !_tried.contains(event.eventId) &&
      needsReplacement(event, event.room.client.roomPreviewLastEvents);

  static void watch(Client client) {
    _refresh(client);
    if (!_watching.add(client)) return;
    client.onSync.stream
        .rateLimit(const Duration(seconds: 5))
        .listen((_) => _refresh(client));
  }

  static void _refresh(Client client) {
    for (final room in client.rooms) {
      if (room.membership != Membership.join) continue;
      _listenForKeys(room);
      if (_inFlight.length >= _maxParallel) continue;
      final lastEvent = room.lastEvent;
      final Future<void> Function() repair;
      if (isPlaceholder(lastEvent)) {
        repair = room.refreshLastEvent;
      } else if (_needsRetime(lastEvent)) {
        repair = () => _replace(room, lastEvent!);
      } else {
        continue;
      }
      _run(room, repair);
    }
  }

  static void _run(Room room, Future<void> Function() repair) {
    if (!_inFlight.add(room.id)) return;
    unawaited(
      repair()
          .catchError((Object e) {
            Logs().w('Vorschau von ${room.id} nicht repariert', e);
          })
          .whenComplete(() {
            _inFlight.remove(room.id);
            _refresh(room.client);
          }),
    );
  }

  /// Kommt ein Raumschlüssel, für den eine Ersatz-Vorschau Ereignisse
  /// übersprungen hat, wird ab dem obersten übersprungenen neu gesucht. Sonst
  /// nur ein normaler Durchlauf: Das SDK hat dann vielleicht die Vorschau
  /// selbst entschlüsselt und sie ist eine Reaktion o. ä. geworden.
  static void _listenForKeys(Room room) {
    if (_keyListened[room] == true) return;
    _keyListened[room] = true;
    room.onSessionKeyReceived.stream.listen((sessionId) {
      final last = room.lastEvent;
      final skipped = last?.unsigned?.tryGetMap<String, Object?>(_skippedKey);
      final until = skipped?.tryGet<int>('until');
      final sessions = skipped?.tryGetList<String>('sessions');
      if (last != null &&
          until != null &&
          (sessions?.contains(sessionId) ?? false)) {
        _run(
          room,
          () => _replace(
            room,
            last,
            notAfter: DateTime.fromMillisecondsSinceEpoch(until),
          ),
        );
      } else {
        _refresh(room.client);
      }
    });
  }

  /// Ersetzt die Vorschau [current] durch die neueste brauchbare Nachricht,
  /// die nicht nach [notAfter] (Vorgabe: Zeit von [current]) liegt.
  static Future<void> _replace(
    Room room,
    Event current, {
    DateTime? notAfter,
  }) async {
    _tried.add(current.eventId);
    final bound = notAfter ?? current.originServerTs;
    final client = room.client;
    final previewTypes = client.roomPreviewLastEvents;
    // Verschlüsselt sieht „Chat geöffnet“ wie eine Nachricht aus: erst
    // entschlüsseln, dann Bearbeitungen und Versteckte überspringen. Ein
    // offener Chat schickt es alle drei Minuten, es können viele in Folge
    // sein: erst die lokale Datenbank, dann seitenweise den Server.
    final skippedSessions = <String>{};
    DateTime? skippedUntil;
    Future<Event?> pick(Iterable<Event> newestFirst) async {
      for (var event in newestFirst) {
        if (event.originServerTs.isAfter(bound)) continue;
        if (event.type == EventTypes.Encrypted) {
          event = await client.encryption?.decryptRoomEvent(event) ?? event;
        }
        if (event.type == EventTypes.Encrypted) {
          final session = event.content.tryGet<String>('session_id');
          if (session != null) skippedSessions.add(session);
          skippedUntil ??= event.originServerTs;
          continue;
        }
        if (newestUsable([event], previewTypes, notAfter: bound) != null) {
          return event;
        }
      }
      return null;
    }

    final local = await client.database.getEventList(room, limit: 200);
    var newest = await pick(local.where((e) => e.status.isSent));
    final filter = StateFilter(types: previewTypes.toList());
    String? from;
    for (var page = 0; newest == null && page < _maxPages; page++) {
      final response = await client.getRoomEvents(
        room.id,
        Direction.b,
        from: from,
        limit: _searchLimit,
        filter: jsonEncode(filter.toJson()),
      );
      newest = await pick(
        response.chunk.map(
          (raw) => Event.fromMatrixEvent(raw, room, status: EventStatus.synced),
        ),
      );
      from = response.end;
      if (from == null || response.chunk.isEmpty) break;
    }
    if (newest == null ||
        newest.eventId == current.eventId ||
        room.lastEvent?.eventId != current.eventId) {
      return;
    }

    if (_isEdit(current.content) &&
        newest.eventId == current.relationshipEventId) {
      // ignore: invalid_use_of_internal_member
      room.lastEvent = Event.fromJson({
        ...current.toJson(),
        'origin_server_ts': newest.originServerTs.millisecondsSinceEpoch,
        'unsigned': {...?current.unsigned, _retimedKey: true},
      }, room);
    } else if (skippedSessions.isNotEmpty) {
      // ignore: invalid_use_of_internal_member
      room.lastEvent = Event.fromJson({
        ...newest.toJson(),
        'unsigned': {
          ...?newest.unsigned,
          _skippedKey: {
            'until': (skippedUntil ?? bound).millisecondsSinceEpoch,
            'sessions': skippedSessions.toList(),
          },
        },
      }, room);
    } else {
      // ignore: invalid_use_of_internal_member
      room.lastEvent = newest;
    }

    // Wie Room.refreshLastEvent: ein leerer Sync speichert die Vorschau und
    // sortiert die Chatliste neu.
    await client.database.transaction(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(
            join: {
              room.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(limited: false),
              ),
            },
          ),
        ),
      ),
    );
    // Lädt das SDK das Ereignis später erneut, wird es wieder ersetzt.
    _tried.remove(current.eventId);
  }
}

/// Was ein Ereignis als Vorschau in der Chatliste taugt
/// ([StaleLastEvents.previewKind]).
enum PreviewKind {
  /// Keine Vorschau: „Noch keine Nachrichten“.
  none,

  /// Platzhalter des SDK, die Nachricht wird geladen: „…“.
  placeholder,

  /// Noch nicht entschlüsselt: „…“, bis der Schlüssel kommt oder eine ältere
  /// Nachricht Vorschau wird.
  undecryptable,

  /// Keine Nachricht für Menschen (Reaktion, „Chat geöffnet“ …).
  hidden,

  /// Eine Nachricht, die die Zeile zeigen kann.
  readable,
}
