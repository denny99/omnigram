import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:matrix/matrix.dart';

/// Messenger (Präsentation in fremden Gruppen): spielt eine Kampagne von
/// mautrix-dndstudio über Relay in einer Signal-, WhatsApp- oder
/// Google-Chat-Gruppe, kommen nur schlichte Nachrichten an, keine State-Events
/// und keine Blöcke. Diese Datei erkennt die Spielleitung („SL“) allein am
/// Inhalt, in jedem Omnigram gleich:
///
/// - im eigenen Raum schreibt der Ghost `@dndstudio_gm:…` (Anzeigename „SL“);
/// - in einer weitergeleiteten Kopie (anderer Server, Puppet des Relays)
///   beginnt der Text mit `SL: `.
///
/// Arten: Antwort (`m.text`), ihre Stimme (`m.audio`, Ogg/Opus, gleich
/// danach), Szenenbild (`m.image`, Titel als Unterschrift) und Angebot
/// (`m.text` mit Frage, `1. …`, `2. …` und `(Zahl oder eigene Worte)`).
abstract final class ForeignTable {
  /// Name der Spielleitung, wie er in den Nachrichten steht.
  static const speaker = 'SL';

  static const _prefix = '$speaker: ';

  /// Letzte Zeile eines Angebots (so schreibt es die Bridge).
  static const offerEnd = '(Zahl oder eigene Worte)';

  static const _ghostLocalpart = '@dndstudio_gm:';

  /// Präfix eines weitergeleiteten Bildes: mit dem Format aus dem README
  /// der Bridge `SL: <Titel>`, mit dem Standard von mautrix-go
  /// `SL sent an image: <Titel>` (ohne Titel nur `SL sent an image`).
  static final _imagePrefix = RegExp(r'^SL(?: sent an image)?(?::\s*|$)');

  /// Unterschrift einer weitergeleiteten Stimme mit dem Standardformat.
  static const _audioDefault = '$speaker sent an audio file';

  /// Wie weit [isTable] im Verlauf zurückschaut.
  static const scanLimit = 300;

  /// Der Ghost der Spielleitung (eigener Raum)?
  static bool isGhost(String senderId) => senderId.startsWith(_ghostLocalpart);

  static bool _isMessage(Event e) =>
      e.type == EventTypes.Message && !e.redacted;

  /// Beginnt der Klartext mit dem Präfix einer weitergeleiteten Kopie?
  static bool hasPrefix(String body) => body.startsWith(_prefix);

  /// [body] ohne `SL: ` am Anfang.
  static String strip(String body) =>
      hasPrefix(body) ? body.substring(_prefix.length) : body;

  /// `formatted_body` ohne `<b>SL</b>: ` / `<strong>SL</strong>: ` / `SL: `.
  static String stripHtml(String html) {
    final m = RegExp(
      r'^\s*(?:<(b|strong)>\s*SL\s*</\1>|SL)(?: sent an image)?\s*:\s*',
    ).firstMatch(html);
    return m == null ? html : html.substring(m.end);
  }

  /// Text der Spielleitung ohne Präfix, wenn [e] eine Antwort oder ein
  /// Angebot der Spielleitung ist (`m.text`/`m.notice`), sonst null.
  static String? textOf(Event e) {
    if (!_isMessage(e)) return null;
    if (e.messageType != MessageTypes.Text &&
        e.messageType != MessageTypes.Notice) {
      return null;
    }
    final body = e.body;
    if (isGhost(e.senderId)) return strip(body).trim();
    if (hasPrefix(body)) return strip(body).trim();
    return null;
  }

  /// Das Angebot in [e], wenn es eins der Spielleitung ist.
  static ForeignOffer? offerOf(Event e) {
    final text = textOf(e);
    return text == null ? null : ForeignOffer.parse(text);
  }

  /// Titel des Szenenbilds, wenn [e] eines der Spielleitung ist.
  static String? sceneTitleOf(Event e) {
    if (!_isMessage(e) || e.messageType != MessageTypes.Image) return null;
    final body = e.body.trim();
    final m = _imagePrefix.firstMatch(body);
    if (m != null) return body.substring(m.end).trim();
    if (!isGhost(e.senderId)) return null;
    // Ohne Unterschrift ist body der Dateiname: dann ohne Titel.
    final filename = e.content.tryGet<String>('filename');
    return body == filename ? '' : body;
  }

  /// Kann [e] eine Stimme sein: `m.audio`, Sprachnachricht oder Ogg, oder
  /// als „SL“ beschriftet. Ob sie zur Spielleitung gehört, entscheidet erst
  /// das Paar (direkt nach einer Antwort desselben Absenders).
  static bool isVoiceCandidate(Event e) {
    if (!_isMessage(e) || e.messageType != MessageTypes.Audio) return false;
    if (e.content.containsKey('org.matrix.msc3245.voice')) return true;
    final mime = e.content.tryGetMap<String, Object?>('info')?['mimetype'];
    if (mime is String && mime.startsWith('audio/ogg')) return true;
    return hasSpeakerLabel(e);
  }

  /// Steht „SL“ als Dateiname oder Unterschrift an der Stimme?
  static bool hasSpeakerLabel(Event e) {
    final filename = e.content.tryGet<String>('filename')?.trim();
    final body = e.body.trim();
    return filename == '$speaker.ogg' ||
        body == speaker ||
        body == '$speaker.ogg' ||
        body.startsWith(_audioDefault) ||
        hasPrefix(body);
  }

  /// Kommt [e] von der Spielleitung (Text, Bild oder beschriftete Stimme)?
  /// Eine unbeschriftete Stimme zählt erst über [voiceFor].
  static bool isSpeakerEvent(Event e) {
    if (!_isMessage(e)) return false;
    if (isGhost(e.senderId)) return true;
    if (textOf(e) != null || sceneTitleOf(e) != null) return true;
    return e.messageType == MessageTypes.Audio && hasSpeakerLabel(e);
  }

  /// Gleicher Sprecher für das Gruppieren der Blasen: die Spielleitung einer
  /// weitergeleiteten Kopie und der Mensch hinter demselben Puppet zählen
  /// verschieden.
  static bool sameSpeaker(Event a, Event b) =>
      a.senderId == b.senderId && isSpeakerEvent(a) == isSpeakerEvent(b);

  /// Ist [room] ein fremder Spieltisch? Nie ein echter Präsentationsraum
  /// (der hat seinen eigenen Weg). Ein einzelnes `SL: hallo` reicht nicht:
  /// es braucht den Ghost, ein Angebot, ein Szenenbild mit `SL: `, eine mit
  /// „SL“ beschriftete Stimme oder eine Antwort mit Stimme direkt danach.
  static bool isTable(Room room, List<Event> eventsNewestFirst) {
    if (isPresentationRoom(room)) return false;
    return looksLikeTable(eventsNewestFirst);
  }

  /// Der Teil von [isTable], der nur auf die Events schaut.
  static bool looksLikeTable(List<Event> eventsNewestFirst) {
    // Reaktionen und Bearbeitungen trennen kein Paar aus Text und Stimme.
    final visible = eventsNewestFirst
        .take(scanLimit)
        .toList()
        .filterByVisibleInGui();
    for (final e in visible) {
      if (!_isMessage(e)) continue;
      if (isGhost(e.senderId)) return true;
      if (offerOf(e) != null) return true;
      if (e.messageType == MessageTypes.Image &&
          _imagePrefix.hasMatch(e.body.trim())) {
        return true;
      }
      if (e.messageType == MessageTypes.Audio && hasSpeakerLabel(e)) {
        return true;
      }
      if (textOf(e) != null && voiceFor(e, visible) != null) {
        return true;
      }
    }
    return false;
  }

  /// Die Stimme zur Antwort [text]: das nächste sichtbare Event danach, wenn
  /// es eine Stimme desselben Absenders ist. [visibleNewestFirst]: die
  /// sichtbaren Events des Raums (ohne Reaktionen und Bearbeitungen), wie
  /// `Timeline.events`. Liegt etwas dazwischen, gibt es kein Paar.
  static Event? voiceFor(Event text, List<Event> visibleNewestFirst) {
    if (textOf(text) == null) return null;
    final i = visibleNewestFirst.indexWhere((e) => e.eventId == text.eventId);
    if (i <= 0) return null;
    final next = visibleNewestFirst[i - 1];
    if (next.senderId != text.senderId || !isVoiceCandidate(next)) return null;
    return next;
  }

  /// Gehört [audio] als Stimme zu der Antwort direkt davor (und steht dann
  /// nicht für sich im Verlauf)?
  static bool isPairedVoice(Event audio, List<Event> visibleNewestFirst) {
    if (!isVoiceCandidate(audio)) return false;
    final i = visibleNewestFirst.indexWhere((e) => e.eventId == audio.eventId);
    if (i < 0 || i + 1 >= visibleNewestFirst.length) return false;
    final before = visibleNewestFirst[i + 1];
    return before.senderId == audio.senderId && textOf(before) != null;
  }

  /// Das neueste Szenenbild der Spielleitung mit Titel.
  static ({Event event, String title})? latestScene(
    Iterable<Event> eventsNewestFirst,
  ) {
    for (final e in eventsNewestFirst) {
      final title = sceneTitleOf(e);
      if (title != null) return (event: e, title: title);
    }
    return null;
  }

  /// Das offene Angebot: die neueste Nachricht der Spielleitung ist ein
  /// Angebot, und danach kam keine andere Nachricht (eine Antwort, egal von
  /// wem). Eine Stimme oder ein Bild der Spielleitung danach lässt es offen.
  static ({Event event, ForeignOffer offer})? openOffer(
    Iterable<Event> eventsNewestFirst,
  ) {
    Event? voice;
    for (final e in eventsNewestFirst) {
      if (!_isMessage(e)) continue;
      if (e.relationshipType == RelationshipTypes.edit ||
          e.relationshipType == RelationshipTypes.reaction) {
        continue;
      }
      final text = textOf(e);
      if (text != null) {
        // Eine unbeschriftete Stimme danach gehört nur zu einer SL-Nachricht
        // desselben Absenders direkt davor (wie in [isPairedVoice]).
        if (voice != null && voice.senderId != e.senderId) return null;
        final offer = ForeignOffer.parse(text);
        return offer == null ? null : (event: e, offer: offer);
      }
      // Eine Stimme direkt nach einer anderen Nachricht ist eine Antwort.
      if (voice != null) return null;
      if (sceneTitleOf(e) != null) continue;
      if (isVoiceCandidate(e)) {
        if (isGhost(e.senderId) || hasSpeakerLabel(e)) continue;
        voice = e;
        continue;
      }
      // Jede andere Nachricht ist eine Antwort.
      return null;
    }
    return null;
  }

  /// Die Abschnitte einer Antwort: Absätze (Leerzeile), ein Absatz
  /// `Name: „…“` (auch `**Name**: „…“`) ist ein NPC.
  static List<LinePart> partsOf(String text) {
    final npc = RegExp(
      r'^\*{0,2}([^*:\n„"]{1,40}?)\*{0,2}:\s*([„"“].*)$',
      dotAll: true,
    );
    return [
      for (final p in text.split(RegExp(r'\n\s*\n')))
        if (p.trim().isNotEmpty)
          if (npc.firstMatch(p.trim()) case final m?)
            LinePart(who: m[1]!.trim(), text: m[2]!.trim())
          else
            LinePart(who: '', text: p.trim()),
    ];
  }

  /// [e] mit Klartext und `formatted_body` ohne Präfix (für die Anzeige
  /// eines Bildes oder Angebots einer weitergeleiteten Kopie).
  static Event withoutPrefix(Event e) {
    final String body;
    final image = e.messageType == MessageTypes.Image
        ? _imagePrefix.firstMatch(e.body)
        : null;
    if (image != null) {
      body = e.body.substring(image.end);
    } else if (hasPrefix(e.body)) {
      body = strip(e.body);
    } else {
      return e;
    }
    final content = {...e.content, 'body': body};
    final html = e.content.tryGet<String>('formatted_body');
    if (html != null) content['formatted_body'] = stripHtml(html);
    return Event.fromJson({...e.toJson(), 'content': content}, e.room);
  }
}

/// Ein Angebot der Spielleitung: Frage und Optionen (ab 1 nummeriert).
class ForeignOffer {
  final String question;
  final List<String> options;

  const ForeignOffer(this.question, this.options);

  /// Fragt die Spielleitung einen Einzelnen, steht vor den Möglichkeiten oft
  /// nur „Eli:“. Dann sagt der Text davor mehr.
  static bool isOnlyName(String question) {
    final line = question.trim();
    return line.isEmpty || line.length <= 40 && line.endsWith(':');
  }

  /// Liest ein Angebot aus [text] (ohne Präfix): Frage, `1. …` `2. …` der
  /// Reihe nach, letzte Zeile [ForeignTable.offerEnd]. Sonst null.
  static ForeignOffer? parse(String text) {
    final lines = text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.length < 2 || lines.last != ForeignTable.offerEnd) return null;
    final numbered = RegExp(r'^(\d+)[.)]\s+(.+)$');
    final question = <String>[];
    final options = <String>[];
    for (final line in lines.sublist(0, lines.length - 1)) {
      final m = numbered.firstMatch(line);
      if (m == null) {
        // Text nach den Optionen: kein Angebot in dieser Form.
        if (options.isNotEmpty) return null;
        question.add(line);
        continue;
      }
      if (int.parse(m[1]!) != options.length + 1) return null;
      options.add(m[2]!.trim());
    }
    if (options.isEmpty) return null;
    return ForeignOffer(question.join('\n'), options);
  }
}
