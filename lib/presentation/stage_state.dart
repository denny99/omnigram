import 'dart:async';

import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Messenger (Präsentationsmodus): was die Bühne gerade zeigt.
enum StageKind {
  /// Nichts (schwarz): Anfang oder `clear`.
  empty,

  /// Ein Bild (`m.image` mit Szenen-Block).
  picture,

  /// Ein Clip (`m.video` mit Szenen-Block); danach [StageState.after] oder
  /// das letzte Bild des Clips.
  video,

  /// Textszene: schwarzer Grund, Titel und Text groß.
  text,

  /// Rückblick: Folien nacheinander, danach bleibt die letzte stehen.
  slides,
}

/// Der Stand der Bühne nach allen bisherigen Events. Unveränderlich; ein
/// neues Event gibt über [fold] einen neuen Stand.
@immutable
class StageState {
  final StageKind kind;

  /// Das `m.image`/`m.video` der Szene, für `MxcImage(event:)`.
  final Event? pictureEvent;

  /// Event-ID des Events, das Bild oder Textszene gesetzt hat; Grundlage
  /// der IDs künstlicher Medien-Events (siehe [mediaEvent]).
  final String? sceneEventId;

  /// Event-ID des letzten Events, das die Bühne geändert hat (auch `keep`).
  /// Ändert sie sich, hat der Renderer etwas zu tun.
  final String? changeEventId;

  /// Brachte die letzte Änderung eine neue Szene (Übergang [transition])
  /// oder nur Wetter/Overlay/Karte auf derselben (`keep`, kein Übergang)?
  final bool sceneChanged;

  /// `fade`, `black` oder `title`; gilt für die letzte neue Szene.
  final String transition;

  /// Einmaliger Effekt der letzten Änderung (`shake`, `flash`), oder null.
  final String? effect;

  final String? title;
  final String text;
  final bool showText;

  /// `rain`, `snow`, `ash`, `fog` oder null.
  final String? weather;
  final String? overlay;
  final OverlayFx? fx;
  final bool still;
  final PresentationMedia? depth;
  final StageMap? map;

  /// Clip: in Schleife?
  final bool loop;

  /// Clip: Bild, das nach dem Ende stehen bleibt.
  final PresentationMedia? after;

  final List<RecapSlide> slides;

  /// Rückblick mit Überschrift „Was bisher geschah“.
  final bool recap;

  /// Abspann über dem abgedunkelten Bild, bis zur nächsten Änderung.
  final Credits? credits;

  const StageState({
    this.kind = StageKind.empty,
    this.pictureEvent,
    this.sceneEventId,
    this.changeEventId,
    this.sceneChanged = false,
    this.transition = 'fade',
    this.effect,
    this.title,
    this.text = '',
    this.showText = false,
    this.weather,
    this.overlay,
    this.fx,
    this.still = false,
    this.depth,
    this.map,
    this.loop = false,
    this.after,
    this.slides = const [],
    this.recap = false,
    this.credits,
  });

  static const empty = StageState();

  /// Hat die Bühne schon einen Stand (Bild, Text, Rückblick oder `clear`)?
  bool get isSet => changeEventId != null;

  /// Füllt die Karte die Bühne (ohne Bild)?
  bool get bigMap => map?.big ?? false;

  /// Ein künstliches Bild-Event für ein Medium dieser Szene, für
  /// `MxcImage(event:)`. Die ID hängt an der mxc-Adresse (`<scene>#<mxc>`),
  /// damit ein neues Bild (etwa eine neue Karte bei `keep`) nie aus dem Cache
  /// des alten kommt; [path] nur, wenn das Medium keine Adresse hat.
  Event mediaEvent(Room room, PresentationMedia media, [String path = '']) =>
      media.toEvent(room, '${sceneEventId ?? 'stage'}#${media.mxc ?? path}');

  /// Das Bild, das steht: das Szenen-Event, nach einem Rückblick die letzte
  /// Folie, nach einem Clip [after] (wenn da).
  Event? standingPicture(Room room) {
    if (kind == StageKind.slides) {
      for (var i = slides.length - 1; i >= 0; i--) {
        final image = slides[i].image;
        if (image != null) return mediaEvent(room, image, 'slide$i');
      }
      return null;
    }
    if (kind == StageKind.video && after != null) {
      return mediaEvent(room, after!, 'after');
    }
    return pictureEvent;
  }

  /// Die Tiefenkarte als Bytes (entschlüsselt), oder null.
  Future<Uint8List?> depthBytes(Room room) async {
    final depth = this.depth;
    if (depth == null) return null;
    return (await mediaEvent(
      room,
      depth,
      'depth',
    ).downloadAndDecryptAttachment()).bytes;
  }

  /// Der Reducer (Spezifikation §2–4, §10): [event] verändert den Stand,
  /// wenn es ein Szenen-Event eines Absenders ist, dem [marker] traut.
  /// Alles andere lässt den Stand, wie er ist.
  StageState fold(Event event, PresentationMarker marker) {
    if (event.redacted || !marker.trusts(event.senderId)) return this;
    final block = SceneBlock.ofEvent(event);
    if (block == null) return this;
    final id = event.eventId;
    final isStage = event.type == PresentationTypes.stage;

    if (isStage && block.clear) {
      return StageState(
        changeEventId: id,
        sceneEventId: id,
        sceneChanged: true,
      );
    }

    final weather = block.hasWeather ? block.weather : this.weather;

    if (isStage && block.keep) {
      // Dasselbe Bild bleibt; nur was im Block steht, ändert sich.
      final overlay = block.hasOverlay ? block.overlay : this.overlay;
      return StageState(
        kind: kind,
        pictureEvent: pictureEvent,
        sceneEventId: sceneEventId,
        changeEventId: id,
        sceneChanged: false,
        transition: transition,
        effect: block.effect,
        title: block.title ?? title,
        text: block.title != null ? block.text : text,
        showText: block.title != null ? block.showText : showText,
        weather: weather,
        overlay: overlay,
        fx: block.hasOverlay ? block.fx : fx,
        still: still,
        depth: depth,
        map: block.hasMap ? block.map : map,
        loop: loop,
        after: after,
        slides: slides,
        recap: recap,
        credits: block.credits,
      );
    }

    if (isStage && block.credits != null && block.slides.isEmpty) {
      // Abspann: rollt über dem stehenden Bild, das bleibt.
      return StageState(
        kind: kind,
        pictureEvent: pictureEvent,
        sceneEventId: sceneEventId,
        changeEventId: id,
        sceneChanged: false,
        transition: transition,
        effect: block.effect,
        title: title,
        text: text,
        showText: showText,
        weather: weather,
        overlay: overlay,
        fx: fx,
        still: still,
        depth: depth,
        map: map,
        loop: loop,
        after: after,
        slides: slides,
        recap: recap,
        credits: block.credits,
      );
    }

    final StageKind newKind;
    if (!isStage) {
      newKind = event.messageType == MessageTypes.Video
          ? StageKind.video
          : StageKind.picture;
    } else if (block.slides.isNotEmpty) {
      newKind = StageKind.slides;
    } else {
      newKind = StageKind.text;
    }
    return StageState(
      kind: newKind,
      pictureEvent: isStage ? null : event,
      sceneEventId: id,
      changeEventId: id,
      sceneChanged: true,
      transition: block.transition,
      effect: block.effect,
      title: block.title,
      text: block.text,
      showText: block.showText,
      weather: weather,
      // Overlay gilt nur für dieses Bild.
      overlay: block.overlay,
      fx: block.overlay == null ? null : block.fx,
      still: block.still,
      depth: isStage ? null : block.depth,
      map: block.map,
      loop: block.loop,
      after: block.after,
      slides: block.slides,
      recap: block.recap,
    );
  }

  /// Der Stand nach [eventsOldestFirst].
  static StageState foldAll(
    Iterable<Event> eventsOldestFirst,
    PresentationMarker marker,
  ) => eventsOldestFirst.fold(empty, (s, e) => s.fold(e, marker));

  /// Wie [foldAll], dazu das `stage`-Event aus dem Raum-State [state]
  /// (Spezifikation §12: die Bridge schickt es als State-Event). Steht es
  /// nicht im geladenen Verlauf (der Gang zurück hörte vorher auf), wird es
  /// nach seiner Serverzeit eingereiht: eine spätere Szene (`m.image`)
  /// ersetzt es dann wie im Verlauf, sonst gilt es.
  static StageState foldWithState(
    List<Event> eventsOldestFirst,
    Event? state,
    PresentationMarker marker,
  ) {
    if (state == null ||
        state.type != PresentationTypes.stage ||
        eventsOldestFirst.any((e) => e.eventId == state.eventId)) {
      return foldAll(eventsOldestFirst, marker);
    }
    var at = eventsOldestFirst.indexWhere(
      (e) => e.originServerTs.isAfter(state.originServerTs),
    );
    if (at < 0) at = eventsOldestFirst.length;
    return foldAll([
      ...eventsOldestFirst.take(at),
      state,
      ...eventsOldestFirst.skip(at),
    ], marker);
  }

  /// Reicht der Verlauf [eventsNewestFirst], um den Stand sicher zu kennen?
  /// Ja, sobald rückwärts ein `clear` kommt oder eine neue Szene, nachdem
  /// (oder bei der) das Wetter feststeht.
  static bool settles(
    Iterable<Event> eventsNewestFirst,
    PresentationMarker marker,
  ) {
    var weatherKnown = false;
    for (final event in eventsNewestFirst) {
      if (!marker.trusts(event.senderId)) continue;
      final block = SceneBlock.ofEvent(event);
      if (block == null) continue;
      final isStage = event.type == PresentationTypes.stage;
      if (isStage && block.clear) return true;
      weatherKnown |= block.hasWeather;
      final setsScene = !isStage || (!block.keep && block.credits == null);
      if (setsScene && weatherKnown) return true;
    }
    return false;
  }
}

/// Ein Ereignis (Wurf, Zeile, Fundstück) mit seiner Ankunft. [live]: kam,
/// während die Bühne offen war (nur dann animieren); beim Öffnen gefundene
/// tragen die Serverzeit.
@immutable
class PresentationMoment<T> {
  final T block;
  final Event event;
  final DateTime arrivedAt;
  final bool live;

  const PresentationMoment(this.block, this.event, this.arrivedAt, this.live);
}

/// Eine Zeile der Erzählung oder Rede.
@immutable
class NarrationLine {
  /// Der Block, wenn die Zeile einen hat (`who`, `seconds`).
  final LineBlock? line;

  /// Klartext der Nachricht (Markdown steht in `event.formattedText`).
  final String text;

  const NarrationLine(this.line, this.text);

  double? get seconds => line?.seconds;
}

/// Hält die Bühne eines Raums aktuell: liest beim Start den Verlauf
/// rückwärts (höchstens [historyLimit] Events), bis der Stand feststeht,
/// und folgt dann neuen Events, State und Tippen.
class PresentationController extends ChangeNotifier {
  final Room room;
  final int historyLimit;

  /// Fremder Spieltisch (Signal-, WhatsApp-, Google-Chat-Gruppe über
  /// Relay): kein Marker und keine Blöcke; die Bühne zeigt das neueste
  /// Szenenbild der Spielleitung (siehe [ForeignTable]).
  final bool foreign;

  PresentationController(
    this.room, {
    this.historyLimit = 300,
    this.foreign = false,
  });

  PresentationMarker? _marker;
  Timeline? _timeline;
  final _subs = <StreamSubscription<Object?>>[];
  bool _disposed = false;

  /// Ist der Raum ein Präsentationsraum?
  static bool isPresentationRoom(Room room) =>
      PresentationMarker.of(room) != null;

  PresentationMarker? get marker => _marker;

  /// Fertig mit dem ersten Laden?
  bool loaded = false;

  StageState stage = StageState.empty;

  /// Kam die letzte Bühnenänderung live (dann mit Übergang/Effekt zeigen)?
  /// Nach dem Öffnen false: Spezifikation §4, ohne Übergang.
  bool animateStage = false;

  PresentationMoment<RollBlock>? roll;
  PresentationMoment<NarrationLine>? line;
  PresentationMoment<FindBlock>? find;

  StatusEntries status = StatusEntries.empty;
  Spotlight spotlight = const Spotlight();
  bool paused = false;

  /// „Spielleitung tut gerade etwas“: der GM-Ghost tippt.
  bool gmTyping = false;

  /// Woran die Spielleitung gerade ist (State table, doing): speaking, drawing, sound, writing, reading, thinking;
  /// leer: nichts gemeldet.
  String gmDoing = '';

  /// Die Pille oben auf der Bühne: die Spielleitung tippt oder ist an etwas.
  bool get gmBusy => gmTyping || gmDoing.isNotEmpty;

  Future<void> start() async {
    // Vor getTimeline (das postLoad aufruft) ist nur wichtiger State geladen.
    await room.postLoad();
    if (_disposed) return;
    if (foreign) return _startForeign();
    _marker = PresentationMarker.of(room);
    _readState();
    final timeline = await room.getTimeline(
      onUpdate: _refold,
      onInsert: (_) => _refold(),
      onChange: (_) => _refold(),
      onRemove: (_) => _refold(),
    );
    if (_disposed) {
      timeline.cancelSubscriptions();
      return;
    }
    _timeline = timeline;
    final marker = _marker;
    while (marker != null &&
        timeline.canRequestHistory &&
        timeline.events.length < historyLimit &&
        !StageState.settles(timeline.events, marker)) {
      final before = timeline.events.length;
      try {
        await timeline.requestHistory(historyCount: 50);
      } catch (e, s) {
        Logs().w('Präsentation: Verlauf nicht geladen', e, s);
        break;
      }
      if (_disposed) return;
      if (timeline.events.length == before) break;
    }
    _refold();
    loaded = true;
    _subs.add(
      room.client.onRoomState.stream
          .where(
            (u) =>
                u.roomId == room.id &&
                (u.state.type == PresentationTypes.marker ||
                    u.state.type.startsWith('${PresentationTypes.marker}.') ||
                    u.state.type == EventTypes.RoomPowerLevels),
          )
          .listen((_) {
            _marker = PresentationMarker.of(room);
            _readState();
            _refold();
          }),
    );
    _subs.add(room.client.onSync.stream.listen((_) => _readTyping()));
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  T? _trustedState<T>(String type, T Function(Map<String, Object?>) parse) {
    final state = room.getState(type);
    final marker = _marker;
    if (state == null || marker == null) return null;
    if (!marker.trusts(state.senderId)) return null;
    return parse(state.content);
  }

  void _readState() {
    status =
        _trustedState(PresentationTypes.status, StatusEntries.fromContent) ??
        StatusEntries.empty;
    spotlight =
        _trustedState(PresentationTypes.spotlight, Spotlight.fromContent) ??
        const Spotlight();
    paused =
        _trustedState(PresentationTypes.table, (c) => c['paused'] == true) ??
        false;
    gmDoing =
        _trustedState(
          PresentationTypes.table,
          (c) => c['doing'] is String ? c['doing'] as String : '',
        ) ??
        '';
    _readTyping(notify: false);
    _notify();
  }

  void _readTyping({bool notify = true}) {
    final gm = _marker?.gmUserId();
    final typing = gm != null && room.typingUsers.any((u) => u.id == gm);
    if (typing == gmTyping) return;
    gmTyping = typing;
    if (notify) _notify();
  }

  /// Start am fremden Spieltisch: Verlauf laden, bis ein Szenenbild da ist.
  Future<void> _startForeign() async {
    final timeline = await room.getTimeline(
      onUpdate: _refold,
      onInsert: (_) => _refold(),
      onChange: (_) => _refold(),
      onRemove: (_) => _refold(),
    );
    if (_disposed) {
      timeline.cancelSubscriptions();
      return;
    }
    _timeline = timeline;
    while (timeline.canRequestHistory &&
        timeline.events.length < historyLimit &&
        ForeignTable.latestScene(timeline.events) == null) {
      final before = timeline.events.length;
      try {
        await timeline.requestHistory(historyCount: 50);
      } catch (e, s) {
        Logs().w('Präsentation: Verlauf nicht geladen', e, s);
        break;
      }
      if (_disposed) return;
      if (timeline.events.length == before) break;
    }
    _refold();
    loaded = true;
    _notify();
  }

  /// Bühne und Untertitel am fremden Spieltisch: das neueste Szenenbild und
  /// die neueste Antwort der Spielleitung.
  void _refoldForeign(Timeline timeline) {
    final events = timeline.events;
    final previous = stage.changeEventId;
    final scene = ForeignTable.latestScene(events);
    final id = scene?.event.eventId;
    stage = scene == null
        ? StageState.empty
        : StageState(
            kind: StageKind.picture,
            pictureEvent: scene.event,
            sceneEventId: id,
            changeEventId: id,
            sceneChanged: true,
            title: scene.title.isEmpty ? null : scene.title,
          );
    animateStage = loaded && stage.changeEventId != previous;
    PresentationMoment<NarrationLine>? found;
    for (final event in events) {
      final text = ForeignTable.textOf(event);
      if (text == null) continue;
      final old = line;
      found = old?.event.eventId == event.eventId
          ? PresentationMoment(
              NarrationLine(null, text),
              event,
              old!.arrivedAt,
              old.live,
            )
          : loaded
          ? PresentationMoment(
              NarrationLine(null, text),
              event,
              DateTime.now(),
              true,
            )
          : PresentationMoment(
              NarrationLine(null, text),
              event,
              event.originServerTs,
              false,
            );
      break;
    }
    line = found;
    _notify();
  }

  void _refold() {
    final timeline = _timeline;
    if (foreign && timeline != null && !_disposed) {
      return _refoldForeign(timeline);
    }
    final marker = _marker;
    if (timeline == null || marker == null || _disposed) return;
    final events = timeline.events;
    final previous = stage.changeEventId;
    final stateStage = room.getState(PresentationTypes.stage);
    stage = StageState.foldWithState(
      events.reversed.toList(),
      stateStage is Event ? stateStage : null,
      marker,
    );
    animateStage = loaded && stage.changeEventId != previous;

    PresentationMoment<T>? moment<T>(
      PresentationMoment<T>? old,
      Event event,
      T block,
    ) {
      if (old?.event.eventId == event.eventId) {
        return PresentationMoment(block, event, old!.arrivedAt, old.live);
      }
      return loaded
          ? PresentationMoment(block, event, DateTime.now(), true)
          : PresentationMoment(block, event, event.originServerTs, false);
    }

    RollBlock? rollFound;
    Event? rollEvent, lineEvent, findEvent;
    FindBlock? findFound;
    for (final event in events) {
      if (rollEvent != null && lineEvent != null && findEvent != null) break;
      if (event.type != EventTypes.Message || event.redacted) continue;
      if (!marker.trusts(event.senderId)) continue;
      final find = FindBlock.ofContent(event.content);
      if (find != null) {
        if (findEvent == null) {
          findEvent = event;
          findFound = find;
        }
        continue;
      }
      if (rollEvent == null && event.messageType == MessageTypes.Notice) {
        final r = RollBlock.ofContent(event.content);
        if (r != null) {
          rollEvent = event;
          rollFound = r;
          continue;
        }
      }
      // Eine Antwort mit Stimme ist m.audio mit dem Block (der Text als
      // Bildunterschrift).
      if (lineEvent == null &&
          (event.messageType == MessageTypes.Text ||
              (event.messageType == MessageTypes.Audio &&
                  LineBlock.ofContent(event.content) != null))) {
        lineEvent = event;
      }
    }
    roll = rollEvent == null ? null : moment(roll, rollEvent, rollFound!);
    find = findEvent == null ? null : moment(find, findEvent, findFound!);
    line = lineEvent == null
        ? null
        : moment(
            line,
            lineEvent,
            NarrationLine(
              LineBlock.ofContent(lineEvent.content),
              lineEvent.body,
            ),
          );
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final sub in _subs) {
      sub.cancel();
    }
    _timeline?.cancelSubscriptions();
    super.dispose();
  }
}
