// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/link_preview/card_formats.dart';
import 'package:fluffychat/networks/system_noise.dart';
import 'package:fluffychat/person_chat/deleted_chats.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:matrix/matrix.dart';

extension VisibleInGuiExtension on List<Event> {
  List<Event> filterByVisibleInGui({
    String? exceptionEventId,
    String? threadId,
  }) => where((event) {
    if (threadId != null &&
        event.relationshipType != RelationshipTypes.reaction) {
      if ((event.relationshipType != RelationshipTypes.thread ||
              event.relationshipEventId != threadId) &&
          event.eventId != threadId) {
        return false;
      }
    } else if (event.relationshipType == RelationshipTypes.thread) {
      return false;
    }
    return event.isVisibleInGui || event.eventId == exceptionEventId;
  }).toList();
}

extension IsStateExtension on Event {
  bool get isVisibleInGui =>
      // always filter out edit and reaction relationships
      !{
        RelationshipTypes.edit,
        RelationshipTypes.reaction,
      }.contains(relationshipType) &&
      // always filter out m.key.* and other known but unimportant events
      !isKnownHiddenStates &&
      // Messenger: was Bridge und Server von selbst erzeugen (Chat erstellt,
      // Einladung angenommen …), immer, siehe system_noise.dart.
      !isSystemNoise &&
      // Messenger: technische Hinweise der Mail-Bridge
      !isHiddenBridgeNotice &&
      // Messenger: Link-Karten zu einer Nachricht (lib/link_preview/), die
      // zeigt die Nachricht selbst.
      type != linkPreviewEventType &&
      // Messenger: Verlauf von vor „Chat leeren“ (deleted_chats.dart)
      !isCleared &&
      // event types to hide: redaction and reaction events
      // if a reaction has been redacted we also want it to be hidden in the timeline
      !{EventTypes.Reaction, EventTypes.Redaction}.contains(type) &&
      // if we enabled to hide all redacted events, don't show those
      (!AppSettings.hideRedactedEvents.value || !redacted) &&
      // if we enabled to hide all unknown events, don't show those
      (!AppSettings.hideUnknownEvents.value || isEventTypeKnown);

  bool get isState => !{EventTypes.Message, EventTypes.Sticker}.contains(type);

  bool get isCollapsedState => !{
    EventTypes.Message,
    EventTypes.Sticker,
    EventTypes.RoomCreate,
    EventTypes.RoomTombstone,
  }.contains(type);

  bool get isKnownHiddenStates =>
      {
        PollEventContent.responseType,
        // Messenger: Signal „Chat geöffnet“ an die WhatsApp-Bridge
        // (person_status.dart); hat keinen Inhalt und gehört nicht in den
        // Verlauf, auch nicht als Träger von Lesebestätigungen.
        'com.deltastone.viewing_chat',
      }.contains(type) ||
      // Messenger (Präsentationsmodus): Bühne, Tisch-State und eigenständige
      // Antwortvorschläge; die Bühne zeigt sie, der Verlauf nicht.
      isHiddenPresentationType(type) ||
      type.startsWith('m.key.verification.');

  /// Messenger: technische Hinweise der Mail-Bridge zu HTML-Mails, die sie
  /// bis 16.12.2026 als eigene `m.notice` schickte. Neue kommen nicht mehr,
  /// die alten stehen noch im Verlauf. Verlauf, Vorschau in der Chatliste
  /// (`StaleLastEvents`) und Mitteilungen übergehen sie.
  bool get isHiddenBridgeNotice =>
      type == EventTypes.Message &&
      messageType == MessageTypes.Notice &&
      _hiddenBridgeNotice.hasMatch(text.trim());
}

/// Die Texte der Mail-Bridge (matrimail) zu eingebetteten Bildern einer
/// HTML-Mail; fest im Code, weil es Ausgaben einer Bridge sind.
final _hiddenBridgeNotice = RegExp(
  r'^(?:Optimized inline resources: moved \d+ embedded data URLs? to media\.'
  r'|Some embedded data URLs? (?:was|were) too large or invalid and (?:was|were) '
  r'omitted \(\d+\)\.)$',
);
