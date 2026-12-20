// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/link_preview/message_link_previews.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat/events/poll.dart';
import 'package:fluffychat/pages/chat/events/video_player.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/presentation/narration_bubble.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../../config/app_config.dart';
import '../../../utils/event_checkbox_extension.dart';
import '../../../utils/file_description.dart';
import '../../../utils/forwarded_notice.dart';
import '../../../utils/platform_infos.dart';
import '../../../utils/url_launcher.dart';
import 'audio_player.dart';
import 'cute_events.dart';
import 'email_message.dart';
import 'file_caption.dart';
import 'forwarded_label.dart';
import 'html_message.dart';
import 'image_bubble.dart';
import 'map_bubble.dart';
import 'message_download_content.dart';

class MessageContent extends StatelessWidget {
  final Event event;
  final Color textColor;
  final Color linkColor;
  final void Function(Event)? onInfoTab;
  final BorderRadius borderRadius;
  final Timeline timeline;
  final bool selected;
  final Set<String> bigEmojis;

  /// Breite des Verlaufs; Bilder mit Text richten sich danach.
  final double timelineWidth;

  const MessageContent(
    this.event, {
    this.onInfoTab,
    super.key,
    required this.timeline,
    required this.textColor,
    required this.linkColor,
    required this.borderRadius,
    required this.selected,
    required this.bigEmojis,
    this.timelineWidth = double.infinity,
  });

  @override
  Widget build(BuildContext context) {
    // Messenger: Die WhatsApp-Bridge markiert weitergeleitete Nachrichten mit
    // „↷ Forwarded“ im Inhalt. Gezeigt wird der Inhalt ohne die Marke und
    // darüber die übersetzte Kopfzeile.
    final shown = event.withoutForwardedNotice;
    if (identical(shown, event)) return _content(context, event);
    final content = _content(context, shown, forwarded: true);
    final theme = Theme.of(context);
    // Bilder, Videos und Sticker ohne Text stehen ohne Blase im Verlauf
    // (noBubble in message.dart); die Kopfzeile bekommt dann ein eigenes
    // Schildchen, damit sie auf jedem Hintergrund lesbar bleibt.
    final withoutBubble =
        {
          MessageTypes.Video,
          MessageTypes.Image,
          MessageTypes.Sticker,
        }.contains(event.messageType) &&
        event.fileDescription == null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (withoutBubble)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                child: ForwardedLabel(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: ForwardedLabel(color: textColor.withAlpha(180)),
          ),
        content,
      ],
    );
  }

  /// Der Inhalt von [event]; mit [forwarded] rückt ein Text näher an die
  /// Kopfzeile „Weitergeleitet“ darüber.
  /// Messenger (Präsentation in fremden Gruppen): Abschnitte und Stimme,
  /// wenn [event] eine Antwort der Spielleitung an einem fremden Spieltisch
  /// ist, sonst null.
  ({List<LinePart> parts, Event? voice})? _foreignAnswer(Event event) {
    final text = ForeignTable.textOf(event);
    if (text == null) return null;
    if (!ForeignTable.isTable(event.room, timeline.events)) return null;
    final parts = ForeignTable.partsOf(text);
    if (parts.isEmpty) return null;
    return (
      parts: parts,
      voice: ForeignTable.voiceFor(
        event,
        timeline.events.filterByVisibleInGui(),
      ),
    );
  }

  Widget _content(BuildContext context, Event event, {bool forwarded = false}) {
    const fontSize = AppConfig.messageFontSize;
    final buttonTextColor = textColor;
    // Messenger (Präsentation): eine Antwort der Spielleitung mit Abschnitten
    // ist eine Blase für sich, mit Stimme samt Abspielknopf.
    // Messenger (Präsentation in fremden Gruppen): eine Antwort der
    // Spielleitung aus schlichten Nachrichten, mit der Stimme direkt danach.
    final foreign = _foreignAnswer(event);
    if (foreign != null) {
      return NarrationBubble(
        event: event,
        parts: foreign.parts,
        voice: foreign.voice,
        textColor: textColor,
        linkColor: linkColor,
      );
    }
    if (event.messageType == MessageTypes.Image &&
        !ForeignTable.isGhost(event.senderId) &&
        ForeignTable.sceneTitleOf(event) != null &&
        ForeignTable.isTable(event.room, timeline.events)) {
      event = ForeignTable.withoutPrefix(event);
    }
    final narration = NarrationBubble.partsOf(event);
    if (narration != null) {
      return NarrationBubble(
        event: event,
        parts: narration,
        textColor: textColor,
        linkColor: linkColor,
      );
    }
    switch (event.type) {
      case EventTypes.Message:
      case EventTypes.Encrypted:
      case EventTypes.Sticker:
        switch (event.messageType) {
          case MessageTypes.Image:
          case MessageTypes.Sticker:
            if (event.redacted) continue textmessage;
            // Messenger (Medien): Bilder mit Text breiter, sonst wird der
            // Text eine schmale Säule.
            final maxSize = event.messageType == MessageTypes.Sticker
                ? 128.0
                : event.fileDescription != null
                ? captionedImageSize(timelineWidth)
                : 256.0;
            final w = event.content
                .tryGetMap<String, Object?>('info')
                ?.tryGet<int>('w');
            final h = event.content
                .tryGetMap<String, Object?>('info')
                ?.tryGet<int>('h');
            var width = maxSize;
            var height = maxSize;
            var fit = event.messageType == MessageTypes.Sticker
                ? BoxFit.contain
                : BoxFit.cover;
            if (w != null && h != null && w > 0 && h > 0) {
              fit = BoxFit.contain;
              if (w > h) {
                width = maxSize;
                height = max(32, maxSize * (h / w));
              } else {
                height = maxSize;
                width = max(32, maxSize * (w / h));
              }
            }
            // Messenger (#3153): Bildtext nicht auf die Breite eines
            // Hochformatbilds quetschen.
            if (event.fileDescription != null) {
              width = maxSize;
            }
            return ImageBubble(
              event,
              width: width,
              height: height,
              fit: fit,
              borderRadius: borderRadius,
              timeline: timeline,
              textColor: textColor,
              onTap: () => showDialog(
                context: context,
                builder: (_) => ImageViewer(
                  event,
                  timeline: timeline,
                  outerContext: context,
                ),
              ),
            );
          case CuteEventContent.eventType:
            return CuteContent(event);
          case MessageTypes.Audio:
            if (PlatformInfos.isMobile ||
                PlatformInfos.isMacOS ||
                PlatformInfos.isWeb ||
                PlatformInfos.isLinux) {
              return AudioPlayerWidget(
                event,
                color: textColor,
                linkColor: linkColor,
                fontSize: fontSize,
              );
            }
            return MessageDownloadContent(
              event,
              textColor: textColor,
              linkColor: linkColor,
            );
          case MessageTypes.Video:
            return EventVideoPlayer(
              event,
              textColor: textColor,
              linkColor: linkColor,
              timeline: timeline,
            );
          case MessageTypes.File:
            if (isEmailHtmlFile(event)) {
              return EmailMessageCard(event: event, textColor: textColor);
            }
            return MessageDownloadContent(
              event,
              textColor: textColor,
              linkColor: linkColor,
            );
          case MessageTypes.Location:
            final geoUri = Uri.tryParse(
              event.content.tryGet<String>('geo_uri')!,
            );
            if (geoUri != null && geoUri.scheme == 'geo') {
              final latlong = geoUri.path
                  .split(';')
                  .first
                  .split(',')
                  .map(double.tryParse)
                  .toList();
              if (latlong.length == 2 &&
                  latlong.first != null &&
                  latlong.last != null) {
                return MapBubble(
                  onTap: () =>
                      UrlLauncher(context, geoUri.toString()).launchUrl(),
                  latitude: latlong.first!,
                  longitude: latlong.last!,
                );
              }
            }
            continue textmessage;
          case MessageTypes.Text:
          case MessageTypes.Notice:
          case MessageTypes.Emote:
          case MessageTypes.None:
          textmessage:
          default:
            if (event.redacted) {
              return RedactionWidget(
                event: event,
                buttonTextColor: buttonTextColor,
                onInfoTab: onInfoTab,
                fontSize: fontSize,
              );
            }
            if (event.messageType == MessageTypes.Text &&
                isEmailHtmlMessage(event)) {
              return EmailMessageCard(event: event, textColor: textColor);
            }
            var html = AppSettings.renderHtml.value && event.isRichMessage
                ? event.formattedText
                : event
                      .calcUnlocalizedBody(hideReply: true)
                      .replaceAll('<', '&lt;')
                      .replaceAll('>', '&gt;');
            if (event.messageType == MessageTypes.Emote) {
              html = '* $html';
            }

            final bigEmotes =
                !event.isRichMessage && bigEmojis.contains(event.body);

            final message = HtmlMessage(
              html: html,
              textColor: textColor,
              room: event.room,
              fontSize: AppConfig.messageFontSize * (bigEmotes ? 5 : 1),
              linkStyle: TextStyle(
                color: linkColor,
                fontSize: AppConfig.messageFontSize,
                decoration: TextDecoration.underline,
                decorationColor: linkColor,
              ),
              onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
              eventId: event.eventId,
              checkboxCheckedEvents: event.aggregatedEvents(
                timeline,
                EventCheckboxRoomExtension.relationshipType,
              ),
            );
            // Messenger: Karten unter Links (lib/link_preview/), nicht bei
            // Hinweisen (Bridge-Bots schicken dort Anmelde-Links). Ist die
            // Nachricht nur ein Link, ersetzt die Karte den Text.
            final withPreviews = event.messageType == MessageTypes.Notice
                ? message
                : MessageLinkPreviews(
                    event: event,
                    timeline: timeline,
                    textColor: textColor,
                    accentColor: linkColor,
                    text: message,
                  );
            return Padding(
              padding: EdgeInsets.fromLTRB(16, forwarded ? 2 : 8, 16, 8),
              child: withPreviews,
            );
        }
      case PollEventContent.startType:
        if (event.redacted) {
          return RedactionWidget(
            event: event,
            buttonTextColor: buttonTextColor,
            onInfoTab: onInfoTab,
            fontSize: fontSize,
          );
        }
        return PollWidget(
          event: event,
          timeline: timeline,
          textColor: textColor,
          linkColor: linkColor,
        );
      case EventTypes.CallInvite:
        return FutureBuilder<User?>(
          future: event.fetchSenderUser(),
          builder: (context, snapshot) {
            return _ButtonContent(
              label: L10n.of(context).startedACall(
                snapshot.data?.calcCleanDisplayname() ??
                    event.senderFromMemoryOrFallback.calcCleanDisplayname(),
              ),
              icon: '📞',
              textColor: buttonTextColor,
              onPressed: () => onInfoTab!(event),
              fontSize: fontSize,
            );
          },
        );
      default:
        return FutureBuilder<User?>(
          future: event.fetchSenderUser(),
          builder: (context, snapshot) {
            return _ButtonContent(
              label: L10n.of(context).userSentUnknownEvent(
                snapshot.data?.calcCleanDisplayname() ??
                    event.senderFromMemoryOrFallback.calcCleanDisplayname(),
                event.type,
              ),
              icon: 'ℹ️',
              textColor: buttonTextColor,
              onPressed: () => onInfoTab!(event),
              fontSize: fontSize,
            );
          },
        );
    }
  }
}

class RedactionWidget extends StatelessWidget {
  const RedactionWidget({
    super.key,
    required this.event,
    required this.buttonTextColor,
    required this.onInfoTab,
    required this.fontSize,
  });

  final Event event;
  final Color buttonTextColor;
  final void Function(Event p1)? onInfoTab;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<User?>(
      future: event.redactedBecause?.fetchSenderUser(),
      builder: (context, snapshot) {
        final reason = event.redactedBecause?.content.tryGet<String>('reason');
        final redactedBy =
            snapshot.data?.calcCleanDisplayname() ??
            event.redactedBecause?.senderId.localpart ??
            L10n.of(context).user;
        return _ButtonContent(
          label: reason == null
              ? L10n.of(context).redactedBy(redactedBy)
              : L10n.of(context).redactedByBecause(redactedBy, reason),
          icon: '🗑️',
          textColor: buttonTextColor.withAlpha(128),
          onPressed: () => onInfoTab!(event),
          fontSize: fontSize,
        );
      },
    );
  }
}

class _ButtonContent extends StatelessWidget {
  final void Function() onPressed;
  final String label;
  final String icon;
  final Color? textColor;
  final double fontSize;

  const _ButtonContent({
    required this.label,
    required this.icon,
    required this.textColor,
    required this.onPressed,
    required this.fontSize,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: InkWell(
        onTap: onPressed,
        child: Text(
          '$icon  $label',
          style: TextStyle(color: textColor, fontSize: fontSize),
        ),
      ),
    );
  }
}
