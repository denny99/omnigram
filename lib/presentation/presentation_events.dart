import 'dart:typed_data';

import 'package:matrix/matrix.dart';

/// Messenger (Präsentationsmodus): die Matrix-Events, mit denen ein Spieltisch
/// (mautrix-dndstudio, später Folien) eine Bühne in einen Raum legt. Die
/// Spezifikation steht in `spec-presentation-events.md`; Feldnamen wie dort.
/// Alle Modelle sind tolerant: unbekannte Felder werden übergangen, fehlende
/// bekommen einen Standard.
abstract final class PresentationTypes {
  /// Raum-Marker (State, state_key `""`).
  static const marker = 'com.deltastone.presentation';

  /// Bühne ohne neues Bild (Timeline, im Verlauf versteckt).
  static const stage = 'com.deltastone.presentation.stage';

  /// Werte der Helden (State).
  static const status = 'com.deltastone.presentation.status';

  /// Wer gerade dran ist (State).
  static const spotlight = 'com.deltastone.presentation.spotlight';

  /// Pause am Tisch (State).
  static const table = 'com.deltastone.presentation.table';

  /// Eigenständige Antwortvorschläge (Timeline, versteckt).
  static const suggestions = 'com.deltastone.suggestions';
}

/// Schlüssel der Blöcke im Inhalt normaler Nachrichten.
abstract final class PresentationKeys {
  static const scene = 'com.deltastone.presentation.scene';
  static const line = 'com.deltastone.presentation.line';
  static const roll = 'com.deltastone.presentation.roll';
  static const find = 'com.deltastone.presentation.find';
  static const suggestions = 'com.deltastone.suggestions';
  static const suggestionReply = 'com.deltastone.suggestion_reply';
}

/// Ob ein Event dieses Typs nie im Verlauf, in der Chatliste oder als
/// Mitteilung erscheint: das `stage`-Event, die State-Events des Tischs und
/// die eigenständigen Vorschläge. Blöcke an `m.image`/`m.text`/`m.notice`
/// bleiben sichtbar (Erzählung, Bilder, Würfe).
bool isHiddenPresentationType(String type) =>
    type == PresentationTypes.marker ||
    type.startsWith('${PresentationTypes.marker}.') ||
    type == PresentationTypes.suggestions;

Map<String, Object?>? _map(Object? v) =>
    v is Map ? v.map((k, v) => MapEntry(k.toString(), v)) : null;

String? _string(Object? v) => v is String ? v : null;

double? _double(Object? v) => v is num ? v.toDouble() : null;

int? _int(Object? v) => v is num ? v.toInt() : null;

bool _bool(Object? v) => v == true;

List<Map<String, Object?>> _maps(Object? v) =>
    v is List ? v.map(_map).whereType<Map<String, Object?>>().toList() : [];

List<String> _strings(Object? v) =>
    v is List ? v.whereType<String>().toList() : const [];

/// Der Raum-Marker `com.deltastone.presentation`.
class PresentationMarker {
  final int version;

  /// Woher die Bühne kommt (`dnd-studio`, später `slides`).
  final String kind;
  final List<String> presenters;

  /// Anfang der Ghost-IDs (`@dndstudio_`), oder null.
  final String? ghostPrefix;

  /// Wer den Marker gesetzt hat.
  final String senderId;

  const PresentationMarker({
    required this.version,
    required this.kind,
    required this.presenters,
    required this.ghostPrefix,
    required this.senderId,
  });

  factory PresentationMarker.fromContent(
    Map<String, Object?> content, {
    String senderId = '',
  }) {
    final prefix = _string(content['ghost_prefix']);
    return PresentationMarker(
      version: _int(content['version']) ?? 1,
      kind: _string(content['kind']) ?? '',
      presenters: _strings(content['presenters']),
      // Ein leerer oder zu kurzer Anfang hieße „alle“: nie.
      ghostPrefix: prefix != null && prefix.startsWith('@') && prefix.length > 2
          ? prefix
          : null,
      senderId: senderId,
    );
  }

  /// Der Marker eines Raums, nur wenn sein Absender dort Power-Level ≥ 50
  /// hat (sonst könnte jeder Mitglied einen Raum zur Bühne erklären und sich
  /// selbst als Spielleitung eintragen). Muster: `teamspeakJoinUri`.
  static PresentationMarker? of(Room room) {
    final state = room.getState(PresentationTypes.marker);
    if (state == null) return null;
    final sender = state.senderId;
    if (room.getPowerLevelByUserId(UserId(sender)).level < 50) return null;
    return PresentationMarker.fromContent(state.content, senderId: sender);
  }

  /// Ob Blöcke von [userId] geglaubt werden.
  bool trusts(String userId) =>
      presenters.contains(userId) ||
      (ghostPrefix != null && userId.startsWith(ghostPrefix!));

  /// Der Ghost der Spielleitung (`@dndstudio_gm:<server>`), wenn sich der
  /// Server aus den Presentern ergibt; für „Spielleitung tippt“.
  String? gmUserId() {
    final prefix = ghostPrefix;
    if (prefix == null) return null;
    for (final p in presenters) {
      final i = p.indexOf(':');
      if (i > 0) return '${prefix}gm${p.substring(i)}';
    }
    return null;
  }
}

/// Ist [room] ein Präsentationsraum (mit vertrauenswürdigem Marker)?
bool isPresentationRoom(Room room) => PresentationMarker.of(room) != null;

/// Glaubt Omnigram Präsentations-Blöcke von [senderId] in [room]?
bool isPresenter(Room room, String senderId) =>
    PresentationMarker.of(room)?.trusts(senderId) ?? false;

/// Ein Medium in einem Block: `{ "url": mxc }` oder `{ "file": EncryptedFile }`,
/// dazu optional `info`. Über [toEvent] wird daraus ein Bild-Event, das
/// `MxcImage(event:)` und `downloadAndDecryptAttachment` (entschlüsselt im
/// SDK) verstehen.
class PresentationMedia {
  final Map<String, Object?> json;

  const PresentationMedia(this.json);

  static PresentationMedia? tryParse(Object? v) {
    final m = _map(v);
    if (m == null) return null;
    if (m['url'] is String || _map(m['file'])?['url'] is String) {
      return PresentationMedia(m);
    }
    return null;
  }

  bool get isEncrypted => json['file'] is Map;

  Uri? get mxc {
    final url = isEncrypted ? _map(json['file'])!['url'] : json['url'];
    return url is String ? Uri.tryParse(url) : null;
  }

  Map<String, Object?> get info => _map(json['info']) ?? const {};

  int? get width => _int(info['w']);
  int? get height => _int(info['h']);
  String? get mimetype => _string(info['mimetype']);

  /// Ein künstliches `m.image` in [room]; [id] muss je Medium gleich bleiben
  /// (etwa Event-ID plus Feldpfad), damit der Cache greift.
  Event toEvent(Room room, String id, {String msgtype = MessageTypes.Image}) =>
      Event(
        type: EventTypes.Message,
        content: {
          'msgtype': msgtype,
          'body': id,
          if (isEncrypted) 'file': json['file'] else 'url': json['url'],
          'info': info,
        },
        eventId: EventId(id),
        senderId: UserId(room.client.userID ?? '@presentation:local'),
        originServerTs: DateTime.fromMillisecondsSinceEpoch(0),
        room: room,
      );

  /// Lädt das Medium und entschlüsselt es, wenn nötig.
  Future<Uint8List> download(Room room, String id) async =>
      (await toEvent(room, id).downloadAndDecryptAttachment()).bytes;
}

/// Eigener Effekt eines Overlays (`fx`).
class OverlayFx {
  final String? tint;
  final double glow, grain, flicker, aberration, pulse;
  final String? particles;

  const OverlayFx({
    this.tint,
    this.glow = 0,
    this.grain = 0,
    this.flicker = 0,
    this.aberration = 0,
    this.pulse = 0,
    this.particles,
  });

  static OverlayFx? tryParse(Object? v) {
    final m = _map(v);
    if (m == null) return null;
    double c(String k) => (_double(m[k]) ?? 0).clamp(0, 1).toDouble();
    return OverlayFx(
      tint: _string(m['tint']),
      glow: c('glow'),
      grain: c('grain'),
      flicker: c('flicker'),
      aberration: c('aberration'),
      pulse: c('pulse'),
      particles: _string(m['particles']),
    );
  }
}

/// Eine Figur auf der Karte (x/y in Prozent).
class MapMarker {
  final String name;
  final double x, y;
  final PresentationMedia? avatar;
  final bool npc;
  final double? fan;
  final bool stand;

  const MapMarker({
    required this.name,
    required this.x,
    required this.y,
    this.avatar,
    this.npc = false,
    this.fan,
    this.stand = false,
  });

  factory MapMarker.fromJson(Map<String, Object?> m) => MapMarker(
    name: _string(m['name']) ?? '',
    x: _double(m['x']) ?? 0,
    y: _double(m['y']) ?? 0,
    avatar: PresentationMedia.tryParse(m['avatar']),
    npc: _bool(m['npc']),
    fan: _double(m['fan']),
    stand: _bool(m['stand']),
  );
}

/// Ein Ort auf der Karte (x/y in Prozent).
class MapPlace {
  final String name;
  final double x, y;

  const MapPlace({required this.name, required this.x, required this.y});
}

/// Die Karte einer Szene (`map`).
class StageMap {
  final String name;
  final PresentationMedia? image;
  final List<MapMarker> markers;
  final List<MapPlace> places;
  final bool placesOff;

  /// Zeilen über die Kartenfelder, `1` = aufgedeckt; leer = kein Nebel.
  final List<String> fog;

  /// Karte füllt die Bühne ohne Bild.
  final bool big;

  const StageMap({
    this.name = '',
    this.image,
    this.markers = const [],
    this.places = const [],
    this.placesOff = false,
    this.fog = const [],
    this.big = false,
  });

  /// [blockBig]: `big` darf auch neben `map` im Block stehen (so schreibt es
  /// der Tisch).
  static StageMap? tryParse(Object? v, {bool blockBig = false}) {
    final m = _map(v);
    if (m == null) return null;
    return StageMap(
      name: _string(m['name']) ?? '',
      image: PresentationMedia.tryParse(m['image']),
      markers: _maps(m['markers']).map(MapMarker.fromJson).toList(),
      places: [
        for (final p in _maps(m['places']))
          MapPlace(
            name: _string(p['name']) ?? '',
            x: _double(p['x']) ?? 0,
            y: _double(p['y']) ?? 0,
          ),
      ],
      placesOff: _bool(m['places_off']) || _bool(m['placesOff']),
      fog: _strings(m['fog']),
      big: blockBig || _bool(m['big']),
    );
  }

  /// Ist Feld [col]/[row] aufgedeckt? Ohne Nebel alles.
  bool revealed(int row, int col) {
    if (fog.isEmpty) return true;
    if (row < 0 || row >= fog.length) return false;
    final line = fog[row];
    return col >= 0 && col < line.length && line[col] == '1';
  }
}

/// Eine Folie eines Rückblicks.
class RecapSlide {
  final PresentationMedia? image;
  final double seconds;
  final String? title;

  const RecapSlide({this.image, this.seconds = 7, this.title});
}

/// Der Abspann.
class Credits {
  final String? title;
  final List<String> heroes, npcs, places, lines;

  const Credits({
    this.title,
    this.heroes = const [],
    this.npcs = const [],
    this.places = const [],
    this.lines = const [],
  });

  static Credits? tryParse(Object? v) {
    final m = _map(v);
    if (m == null) return null;
    return Credits(
      title: _string(m['title']),
      heroes: _strings(m['heroes']),
      npcs: _strings(m['npcs']),
      places: _strings(m['places']),
      lines: _strings(m['lines']),
    );
  }
}

/// Der Szenen-Block (am `m.image`/`m.video`) oder der Inhalt eines
/// `stage`-Events. Für Felder, deren Fehlen etwas bedeutet (`weather`,
/// `overlay`), gibt es `has…`.
class SceneBlock {
  final String? id;
  final String? title;
  final String text;
  final bool showText;

  /// `fade` (Standard), `black` oder `title`.
  final String transition;

  /// `shake`, `flash` oder null; einmalig.
  final String? effect;

  /// Feld `weather` vorhanden? Fehlt es, bleibt das Wetter.
  final bool hasWeather;

  /// `rain`, `snow`, `ash`, `fog`; null für `none`.
  final String? weather;

  final bool hasOverlay;
  final String? overlay;
  final OverlayFx? fx;
  final bool still;
  final PresentationMedia? depth;
  final StageMap? map;
  final bool hasMap;

  // Nur im stage-Event:
  final bool clear;
  final bool keep;
  final List<RecapSlide> slides;
  final bool recap;
  final Credits? credits;

  // Nur am m.video:
  final bool loop;
  final PresentationMedia? after;

  const SceneBlock({
    this.id,
    this.title,
    this.text = '',
    this.showText = false,
    this.transition = 'fade',
    this.effect,
    this.hasWeather = false,
    this.weather,
    this.hasOverlay = false,
    this.overlay,
    this.fx,
    this.still = false,
    this.depth,
    this.map,
    this.hasMap = false,
    this.clear = false,
    this.keep = false,
    this.slides = const [],
    this.recap = false,
    this.credits,
    this.loop = false,
    this.after,
  });

  factory SceneBlock.fromJson(Map<String, Object?> m) {
    final weather = _string(m['weather']);
    final overlay = _string(m['overlay']);
    final transition = _string(m['transition']);
    return SceneBlock(
      id: _string(m['id']),
      title: _string(m['title']),
      text: _string(m['text']) ?? '',
      showText: _bool(m['show_text']),
      transition: const {'fade', 'black', 'title'}.contains(transition)
          ? transition!
          : 'fade',
      effect: _string(m['effect']),
      hasWeather: m.containsKey('weather'),
      weather: weather == null || weather == 'none' || weather.isEmpty
          ? null
          : weather,
      hasOverlay: m.containsKey('overlay'),
      overlay: overlay == null || overlay.isEmpty ? null : overlay,
      fx: OverlayFx.tryParse(m['fx']),
      still: _bool(m['still']),
      depth: PresentationMedia.tryParse(m['depth']),
      hasMap: m.containsKey('map'),
      map: StageMap.tryParse(m['map'], blockBig: _bool(m['big'])),
      clear: _bool(m['clear']),
      keep: _bool(m['keep']),
      slides: [
        for (final s in _maps(m['slides']))
          RecapSlide(
            image: PresentationMedia.tryParse(s['image']),
            seconds: _double(s['seconds']) ?? 7,
            title: _string(s['title']),
          ),
      ],
      recap: _bool(m['recap']),
      credits: Credits.tryParse(m['credits']),
      loop: _bool(m['loop']),
      after: PresentationMedia.tryParse(m['after']),
    );
  }

  /// Der Block eines vertrauenswürdigen Events: am `m.image`/`m.video` unter
  /// [PresentationKeys.scene], beim `stage`-Event der ganze Inhalt.
  static SceneBlock? ofEvent(Event event) {
    if (event.type == PresentationTypes.stage) {
      return SceneBlock.fromJson(event.content);
    }
    if (event.type != EventTypes.Message) return null;
    if (event.messageType != MessageTypes.Image &&
        event.messageType != MessageTypes.Video) {
      return null;
    }
    final block = _map(event.content[PresentationKeys.scene]);
    return block == null ? null : SceneBlock.fromJson(block);
  }
}

/// Zeile einer Erzählung oder Rede.
class LineBlock {
  final String? who;

  /// Lesezeit in Sekunden, oder null.
  final double? seconds;

  /// Die Abschnitte einer Antwort der Spielleitung (Erzähler, NPC, Erzähler
  /// …), leer bei einer Zeile ohne `parts`.
  final List<LinePart> parts;

  const LineBlock({this.who, this.seconds, this.parts = const []});

  static LineBlock? ofContent(Map<String, Object?> content) {
    final m = _map(content[PresentationKeys.line]);
    if (m == null) return null;
    return LineBlock(
      who: _string(m['who']),
      seconds: _double(m['seconds']),
      parts: [
        for (final p in _maps(m['parts']))
          if ((_string(p['text']) ?? '').trim().isNotEmpty)
            LinePart(
              who: _string(p['who']) ?? '',
              text: _string(p['text'])!.trim(),
              avatar: _string(p['avatar']),
              seconds: _double(p['seconds']),
            ),
      ],
    );
  }
}

/// Ein Abschnitt einer Antwort: [who] leer ist der Erzähler; [avatar] das
/// mxc des NPC, wenn die Bridge es kennt.
class LinePart {
  final String who;
  final String text;
  final String? avatar;
  final double? seconds;

  const LinePart({
    required this.who,
    required this.text,
    this.avatar,
    this.seconds,
  });

  bool get isNarrator => who.isEmpty;
}

/// Ein Würfel eines Wurfs.
class RolledDie {
  final int sides;
  final int value;
  final bool kept;

  const RolledDie({required this.sides, required this.value, this.kept = true});
}

/// Ein Wurf (`m.notice` mit Block).
class RollBlock {
  final String? system, who, label, verdict;
  final List<RolledDie> dice;
  final num? total;

  /// Erfolg (true), Fehlschlag (false), unbekannt (null).
  final bool? ok;

  const RollBlock({
    this.system,
    this.who,
    this.label,
    this.verdict,
    this.dice = const [],
    this.total,
    this.ok,
  });

  static RollBlock? ofContent(Map<String, Object?> content) {
    final m = _map(content[PresentationKeys.roll]);
    if (m == null) return null;
    final ok = m['ok'];
    return RollBlock(
      system: _string(m['system']),
      who: _string(m['who']),
      label: _string(m['label']),
      verdict: _string(m['verdict']),
      dice: [
        for (final d in _maps(m['dice']))
          RolledDie(
            sides: _int(d['sides']) ?? 0,
            value: _int(d['value']) ?? 0,
            kept: d['kept'] != false,
          ),
      ],
      total: m['total'] is num ? m['total'] as num : null,
      ok: ok is bool ? ok : null,
    );
  }

  /// Flackerdauer nach Spezifikation: 1,2 s plus 90 ms je Würfel.
  Duration get flicker => Duration(milliseconds: 1200 + 90 * dice.length);
}

/// Ein Fundstück (`m.image` oder `m.text` mit Block).
class FindBlock {
  final String title;
  final String text;

  const FindBlock({this.title = '', this.text = ''});

  static FindBlock? ofContent(Map<String, Object?> content) {
    final m = _map(content[PresentationKeys.find]);
    if (m == null) return null;
    return FindBlock(
      title: _string(m['title']) ?? '',
      text: _string(m['text']) ?? '',
    );
  }
}

/// Werte eines Helden oder Gegners.
class StatusEntry {
  final String name;
  final Map<String, String> values;
  final List<String> conditions;
  final bool foe;

  const StatusEntry({
    required this.name,
    this.values = const {},
    this.conditions = const [],
    this.foe = false,
  });

  /// Labels, die als Lebenspunkte zählen (klein geschrieben).
  static const lifeLabels = {'tp', 'hp', 'lp', 'leben', 'ausdauer', 'health'};

  /// Ist ein Lebenswert bei ≤ 25 % (z. B. `TP: 5/22`)? Dann pulsiert ein
  /// roter Rand.
  bool get isLow => values.entries.any(
    (e) =>
        lifeLabels.contains(e.key.trim().toLowerCase()) && lifeIsLow(e.value),
  );

  /// `"5/22"` → true (≤ 25 %); ohne Maximum oder bei Unsinn false.
  static bool lifeIsLow(String value) {
    final m = RegExp(
      r'^\s*(-?\d+(?:[.,]\d+)?)\s*/\s*(\d+(?:[.,]\d+)?)\s*$',
    ).firstMatch(value);
    if (m == null) return false;
    final now = double.parse(m[1]!.replaceAll(',', '.'));
    final max = double.parse(m[2]!.replaceAll(',', '.'));
    if (max <= 0) return false;
    return now / max <= 0.25;
  }
}

/// Inhalt von `com.deltastone.presentation.status`.
class StatusEntries {
  final List<StatusEntry> entries;

  const StatusEntries(this.entries);

  static const empty = StatusEntries([]);

  factory StatusEntries.fromContent(Map<String, Object?> content) {
    final m = _map(content['entries']) ?? const {};
    return StatusEntries([
      for (final e in m.entries)
        if (_map(e.value) case final v?)
          StatusEntry(
            name: e.key,
            values: {
              for (final x in (_map(v['values']) ?? const {}).entries)
                if (x.value is String || x.value is num)
                  x.key: x.value.toString(),
            },
            conditions: _strings(v['conditions']),
            foe: _bool(v['foe']),
          ),
    ]);
  }
}

/// Inhalt von `com.deltastone.presentation.spotlight`.
class Spotlight {
  final String who;
  final String? ask;
  final PresentationMedia? avatar;

  const Spotlight({this.who = '', this.ask, this.avatar});

  bool get isEmpty => who.isEmpty;

  factory Spotlight.fromContent(Map<String, Object?> content) {
    final avatar = content['avatar'];
    return Spotlight(
      who: _string(content['who']) ?? '',
      ask: _string(content['ask']),
      avatar: avatar is String
          ? PresentationMedia({'url': avatar})
          : PresentationMedia.tryParse(avatar),
    );
  }
}
