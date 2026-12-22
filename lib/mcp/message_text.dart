import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/networks/bridge_invite_push_rules.dart';
import 'package:fluffychat/utils/forwarded_notice.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/read_marker_extension.dart';
import 'package:fluffychat/utils/plain_text_body.dart';
import 'package:matrix/matrix.dart';

import 'chat_media.dart';
import 'mcp_protocol.dart';

// Nachrichten als Text und JSON für Claude, von mehreren Werkzeugen benutzt.

/// Gelesen heißt bei Mails womöglich Papierkorb; das muss Claude wissen.
const markReadMailWarning =
    'E-mail chats: if trash_on_read is on (get_mail_settings), marking as '
    'read moves the mails to the mailbox\'s trash; check that and get the '
    'user\'s confirmation first.';

/// Markiert [room] als gelesen wie beim Öffnen in der App; gibt die ID des
/// letzten Ereignisses zurück.
Future<String> markRoomRead(Room room) async {
  // Ohne Nachricht (nur Zustand, etwa die Einladung der Bridge) das neueste
  // Ereignis vom Server, sonst bliebe dessen Zähler stehen.
  final lastId =
      room.lastEvent?.eventId ?? await latestEventId(room.client, room.id);
  if (lastId == null) {
    throw const McpToolException('This room has no events yet.');
  }
  if (room.lastEvent != null) {
    // Messenger (#3764): Bestätigung auch über versteckte Reaktionen.
    await room.markAsRead();
  } else {
    await room.setReadMarker(
      lastId,
      mRead: lastId,
      public: AppSettings.sendPublicReadReceipts.value,
    );
    if (room.markedUnread) await room.markUnread(false);
  }
  return lastId;
}

/// Eine Nachricht für read_messages. [display] ist die zuletzt bearbeitete
/// Fassung; Anhänge beschreibt `media`, damit Claude get_media aufruft.
Map<String, Object?> messageJson(
  Client client,
  MatrixLocalizations i18n,
  Event event,
  Event display, {
  Timeline? timeline,
}) {
  final relates = event.content['m.relates_to'];
  final inReplyTo = relates is Map ? relates['m.in_reply_to'] : null;
  final replyTo = inReplyTo is Map ? inReplyTo['event_id'] : null;
  return {
    'event_id': event.eventId,
    'sender': event.senderFromMemoryOrFallback.calcDisplayname(i18n: i18n),
    'own': event.senderId == client.userID,
    'time': isoLocal(event.originServerTs),
    // Messenger: ohne das „↷ Forwarded“ der WhatsApp-Bridge, dafür als Feld.
    'text': messageText(display.withoutForwardedNotice, i18n),
    'media': ?mediaInfo(event),
    if (display.isForwarded) 'forwarded': true,
    if (replyTo is String) 'reply_to': replyTo,
    if (relates is Map && relates['rel_type'] == RelationshipTypes.thread)
      'thread_root': relates['event_id'],
    if (display.eventId != event.eventId) 'edited': true,
    if (timeline != null) ...{
      'reactions': ?_reactions(i18n, event, timeline),
      'poll': ?pollJson(i18n, event, timeline),
    },
  };
}

/// Emoji → Namen derer, die damit reagiert haben.
Map<String, List<String>>? _reactions(
  MatrixLocalizations i18n,
  Event event,
  Timeline timeline,
) {
  final result = <String, List<String>>{};
  for (final r in event.aggregatedEvents(
    timeline,
    RelationshipTypes.reaction,
  )) {
    final key = r.content
        .tryGetMap<String, Object?>('m.relates_to')
        ?.tryGet<String>('key');
    if (key == null || r.redacted) continue;
    (result[key] ??= []).add(
      r.senderFromMemoryOrFallback.calcDisplayname(i18n: i18n),
    );
  }
  return result.isEmpty ? null : result;
}

/// Frage, Antworten mit Stimmen und ob die Umfrage beendet ist; null, wenn
/// [event] keine Umfrage ist.
Map<String, Object?>? pollJson(
  MatrixLocalizations i18n,
  Event event,
  Timeline timeline,
) {
  if (event.type != PollEventContent.startType || event.redacted) return null;
  final PollStartContent poll;
  try {
    poll = event.parsedPollEventContent.pollStartContent;
  } catch (_) {
    return null;
  }
  final ended = event.getPollHasBeenEnded(timeline);
  final votes = event.getPollResponses(timeline);
  // Verdeckte Umfragen zeigen Stimmen auch in der App erst am Ende.
  final hidden = poll.kind == PollKind.undisclosed && !ended;
  return {
    'question': poll.question.mText,
    'max_selections': poll.maxSelections,
    'ended': ended,
    if (hidden) 'votes_hidden_until_end': true,
    'answers': [
      for (final a in poll.answers)
        {
          'id': a.id,
          'text': a.mText,
          if (!hidden)
            'votes': votes.values.where((ids) => ids.contains(a.id)).length,
          if (votes[event.room.client.userID]?.contains(a.id) ?? false)
            'own_vote': true,
        },
    ],
  };
}

/// Lokale Zeit als ISO 8601 mit Zeitzone („2026-12-14T09:30:00+01:00“),
/// damit Claude „heute früh“ richtig einordnet.
String isoLocal(DateTime time) {
  final local = time.toLocal();
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final hours = offset.inHours.abs().toString().padLeft(2, '0');
  final minutes = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
  final base = local.toIso8601String().split('.').first;
  return '$base$sign$hours:$minutes';
}

/// Der Text einer Nachricht für Claude: entschlüsselter Klartext ohne
/// Antwort-Zitat, Medien als „[Bild] Dateiname“.
String messageText(Event event, MatrixLocalizations i18n) {
  if (event.redacted) return '[Gelöscht]';
  if (event.type == EventTypes.Encrypted) return '[Nicht entschlüsselt]';
  if (event.type == EventTypes.Sticker) return '[Sticker] ${event.body}';
  if (event.type == EventTypes.Message) {
    final label = switch (event.messageType) {
      MessageTypes.Image => 'Bild',
      MessageTypes.Video => 'Video',
      MessageTypes.Audio =>
        event.content.containsKey('org.matrix.msc3245.voice')
            ? 'Sprachnachricht'
            : 'Audio',
      MessageTypes.File => 'Datei',
      MessageTypes.Location => 'Standort',
      _ => null,
    };
    if (label != null) {
      final filename = event.content['filename'];
      // Mit eigenem Dateinamen ist body die Bildunterschrift.
      if (filename is String && filename.isNotEmpty && filename != event.body) {
        return '[$label] $filename: ${event.body}';
      }
      return '[$label] ${event.body}';
    }
  }
  return event.calcLocalizedPlainText(i18n, hideReply: true);
}
