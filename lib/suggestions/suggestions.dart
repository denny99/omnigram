import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';

/// Messenger (Antwortvorschläge, Spezifikation §9): ein Eintrag eines
/// Angebots, an eine Person (`for`) oder alle (null).
@immutable
class SuggestionEntry {
  final String? forUser;

  /// Anzeigename (Held), kann leer sein.
  final String label;
  final String ask;

  /// 1–4 Optionen.
  final List<String> options;

  const SuggestionEntry({
    this.forUser,
    this.label = '',
    this.ask = '',
    this.options = const [],
  });

  factory SuggestionEntry.fromJson(Map<Object?, Object?> m) {
    final options = m['options'];
    final forUser = m['for'];
    return SuggestionEntry(
      forUser: forUser is String && forUser.isNotEmpty ? forUser : null,
      label: m['label'] is String ? m['label'] as String : '',
      ask: m['ask'] is String ? m['ask'] as String : '',
      options: options is List
          ? options
                .whereType<String>()
                .where((o) => o.trim().isNotEmpty)
                .take(4)
                .toList()
          : const [],
    );
  }
}

/// Ein Angebot: der Block `com.deltastone.suggestions` an [event].
@immutable
class SuggestionOffer {
  final String id;
  final List<SuggestionEntry> entries;
  final Event event;

  const SuggestionOffer(this.id, this.entries, this.event);

  /// Das Angebot an [event] (an einer Nachricht oder als eigenes Event).
  static SuggestionOffer? ofEvent(Event event) {
    if (event.redacted) return null;
    // Als eigenes Event darf der Block der ganze Inhalt sein, an einer
    // Nachricht steht er unter seinem Schlüssel.
    final block =
        event.type == PresentationTypes.suggestions &&
            event.content['entries'] is List
        ? event.content
        : event.content[PresentationKeys.suggestions];
    if (block is! Map) return null;
    final id = block['id'];
    final entries = block['entries'];
    return SuggestionOffer(
      id is String ? id : (id?.toString() ?? ''),
      entries is List
          ? entries.whereType<Map>().map(SuggestionEntry.fromJson).toList()
          : const [],
      event,
    );
  }
}

/// Ein offener Eintrag mit seinem Index im Angebot.
typedef OpenSuggestion = ({int index, SuggestionEntry entry});

/// Die Antwort-Markierung `com.deltastone.suggestion_reply`.
typedef SuggestionReply = ({String id, int entry, int option});

SuggestionReply? suggestionReplyOf(Event event) {
  final m = event.content[PresentationKeys.suggestionReply];
  if (m is! Map) return null;
  final id = m['id'];
  final entry = m['entry'];
  final option = m['option'];
  if (entry is! int) return null;
  return (
    id: id is String ? id : (id?.toString() ?? ''),
    entry: entry,
    option: option is int ? option : 0,
  );
}

/// Das aktuelle Angebot und seine offenen Einträge für [myUserId].
///
/// - Aktuell ist das neueste Event mit Block von einem Absender, dem
///   [trusted] glaubt (außerhalb von Präsentationsräumen: jeder außer mir).
/// - `entries: []` nimmt es weg.
/// - Gezeigt werden Einträge an mich oder an alle.
/// - Erledigt ist ein Eintrag, wenn nach dem Angebot eine Antwort mit
///   passendem `id`/`entry` kam: von mir, bei `for: null` von irgendwem.
///   Eine freie Antwort (ohne Block) von mir nach dem Angebot erledigt alle
///   meine Einträge; freie Nachrichten anderer erledigen nichts.
///
/// [eventsNewestFirst] wie in `Timeline.events`.
({SuggestionOffer offer, List<OpenSuggestion> open})? openSuggestions(
  Iterable<Event> eventsNewestFirst, {
  required String myUserId,
  required bool Function(String senderId) trusted,
}) {
  final replies = <({String sender, SuggestionReply reply})>[];
  var iAnsweredFreely = false;
  for (final event in eventsNewestFirst) {
    if (event.redacted) continue;
    final offer = SuggestionOffer.ofEvent(event);
    if (offer != null &&
        event.senderId != myUserId &&
        trusted(event.senderId)) {
      if (offer.entries.isEmpty) return null;
      final open = <OpenSuggestion>[];
      for (var i = 0; i < offer.entries.length; i++) {
        final entry = offer.entries[i];
        if (entry.options.isEmpty) continue;
        if (entry.forUser != null && entry.forUser != myUserId) continue;
        if (iAnsweredFreely) continue;
        final done = replies.any(
          (r) =>
              r.reply.id == offer.id &&
              r.reply.entry == i &&
              (r.sender == myUserId || entry.forUser == null),
        );
        if (!done) open.add((index: i, entry: entry));
      }
      return open.isEmpty ? null : (offer: offer, open: open);
    }
    if (event.type != EventTypes.Message) continue;
    final reply = suggestionReplyOf(event);
    if (reply != null) {
      replies.add((sender: event.senderId, reply: reply));
    } else if (event.senderId == myUserId) {
      iAnsweredFreely = true;
    }
  }
  return null;
}

/// Der Inhalt der Antwort auf Option [option] (ab 0) von Eintrag [entry].
Map<String, Object?> suggestionReplyContent(
  SuggestionOffer offer,
  int entry,
  int option,
) => {
  'msgtype': MessageTypes.Text,
  'body': offer.entries[entry].options[option],
  PresentationKeys.suggestionReply: {
    'id': offer.id,
    'entry': entry,
    // Optionen zählen in der Spezifikation ab 1.
    'option': option + 1,
  },
};
