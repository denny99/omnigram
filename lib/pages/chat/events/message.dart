// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat/emoji_picker_dialog.dart';
import 'package:fluffychat/person_chat/delete_on_read_widgets.dart';
import 'package:fluffychat/person_chat/message_context_menu.dart';
import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/utils/adaptive_bottom_sheet.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/member_actions_popup_menu_button.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../../config/app_config.dart';
import '../sticker_picker_dialog.dart';
import 'message_content.dart';
import 'message_reactions.dart';
import 'reply_content.dart';
import 'state_message.dart';
import 'swipe_to_reply.dart';

class Message extends StatelessWidget {
  final Event event;
  final Event? nextEvent;
  final Event? previousEvent;
  final bool displayReadMarker;
  final void Function(Event) onSelect;
  final void Function(Event) onInfoTab;
  final void Function(String) scrollToEventId;
  final void Function() onSwipe;
  final void Function() onMention;
  final void Function() onEdit;
  final void Function(EventId eventId)? enterThread;
  final bool longPressSelect;
  final bool selected;
  final bool singleSelected;
  final Timeline timeline;
  final bool highlightMarker;
  final bool animateIn;
  final bool wallpaperMode;
  final ScrollController scrollController;
  final List<Color> colors;
  final void Function()? onExpand;
  final bool isCollapsed;
  final Set<String> bigEmojis;

  /// Logo des Netzes neben der Uhrzeit, nur im Personen-Chat gesetzt, wo
  /// Nachrichten aus mehreren Räumen in einem Verlauf stehen.
  final Widget? networkBadge;

  /// Messenger (Nachrichten-Menü): gesetzt, öffnet Rechtsklick, langes
  /// Drücken und die Knöpfe beim Überfahren das Menü der Nachricht
  /// (message_context_menu.dart); Tippen wählt dann nichts aus, und mit
  /// [longPressSelect] (Mehrfachauswahl) schaltet Tippen die Auswahl um.
  final void Function(MessageMenuAnchor anchor, {bool reactionsOnly})?
  onContextMenu;

  const Message(
    this.event, {
    this.nextEvent,
    this.previousEvent,
    this.displayReadMarker = false,
    this.longPressSelect = false,
    required this.bigEmojis,
    required this.onSelect,
    required this.onInfoTab,
    required this.scrollToEventId,
    required this.onSwipe,
    this.selected = false,
    required this.onEdit,
    required this.singleSelected,
    required this.timeline,
    this.highlightMarker = false,
    this.animateIn = false,
    this.wallpaperMode = false,
    required this.onMention,
    required this.scrollController,
    required this.colors,
    this.onExpand,
    required this.enterThread,
    this.isCollapsed = false,
    this.networkBadge,
    this.onContextMenu,
    super.key,
  });

  // Messenger: auf breiten Fenstern nutzt die Zeile die ganze Breite des
  // Verlaufs und die Blase bis zu 65 % davon (FluffyThemes.bubbleMaxWidth).
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, outer) => _buildMessage(context, outer.maxWidth),
  );

  Widget _buildMessage(BuildContext context, double timelineWidth) {
    final theme = Theme.of(context);

    if (!{
      EventTypes.Message,
      EventTypes.Sticker,
      EventTypes.CallInvite,
      PollEventContent.startType,
    }.contains(event.type)) {
      if (event.type.startsWith('m.call.')) {
        return const SizedBox.shrink();
      }
      return StateMessage(event, onExpand: onExpand, isCollapsed: isCollapsed);
    }

    if (event.type == EventTypes.Message &&
        event.messageType == EventTypes.KeyVerificationRequest) {
      return StateMessage(event);
    }

    final client = Matrix.of(context).client;
    final ownMessage = event.senderId == client.userID;
    final alignment = ownMessage ? Alignment.topRight : Alignment.topLeft;

    var color = theme.colorScheme.surfaceContainerHigh;
    final displayTime =
        event.type == EventTypes.RoomCreate ||
        previousEvent == null ||
        !event.originServerTs.sameEnvironment(previousEvent!.originServerTs);

    final nextEventSameSender =
        nextEvent != null &&
        {EventTypes.Message, EventTypes.Sticker}.contains(nextEvent!.type) &&
        // Messenger (Präsentation in fremden Gruppen): SL und der Mensch
        // hinter demselben Puppet sind verschiedene Sprecher.
        ForeignTable.sameSpeaker(nextEvent!, event) &&
        nextEvent!.originServerTs.sameEnvironment(event.originServerTs);

    final previousEventSameSender =
        previousEvent != null &&
        {
          EventTypes.Message,
          EventTypes.Sticker,
        }.contains(previousEvent!.type) &&
        ForeignTable.sameSpeaker(previousEvent!, event) &&
        previousEvent!.originServerTs.sameEnvironment(event.originServerTs);

    final textColor = ownMessage
        ? theme.onBubbleColor
        : theme.colorScheme.onSurface;

    final linkColor = ownMessage
        ? theme.brightness == Brightness.light
              ? theme.colorScheme.primaryFixed
              : theme.colorScheme.onTertiaryContainer
        : theme.colorScheme.primary;

    final rowMainAxisAlignment = ownMessage
        ? MainAxisAlignment.end
        : MainAxisAlignment.start;

    final displayEvent = event.getDisplayEvent(timeline);
    const hardCorner = Radius.circular(3);
    const roundedCorner = Radius.circular(AppConfig.borderRadius);
    final borderRadius = BorderRadius.only(
      topLeft: !ownMessage ? hardCorner : roundedCorner,
      topRight: ownMessage && nextEventSameSender ? hardCorner : roundedCorner,
      bottomLeft: !ownMessage && previousEventSameSender
          ? hardCorner
          : roundedCorner,
      bottomRight: ownMessage ? hardCorner : roundedCorner,
    );
    const avatarSize = Avatar.defaultSize;
    final noBubble =
        ({
          MessageTypes.Video,
          MessageTypes.Image,
          MessageTypes.Sticker,
        }.contains(event.messageType) &&
        event.fileDescription == null &&
        !event.redacted);

    if (ownMessage) {
      // Messenger: Fehler-Blase wie bubbleColor (hell kräftig, dunkel
      // Container), damit onBubbleColor darauf lesbar bleibt.
      color = displayEvent.status.isError
          ? theme.brightness == Brightness.light
                ? theme.colorScheme.error
                : theme.colorScheme.errorContainer
          : theme.bubbleColor;
    }

    final sentReactions = <String>{};
    if (singleSelected) {
      sentReactions.addAll(
        event
            .aggregatedEvents(timeline, RelationshipTypes.reaction)
            .where(
              (event) =>
                  event.senderId == event.room.client.userID &&
                  event.type == 'm.reaction',
            )
            .map(
              (event) => event.content
                  .tryGetMap<String, Object?>('m.relates_to')
                  ?.tryGet<String>('key'),
            )
            .whereType<String>(),
      );
    }

    final hasReactions = event.hasAggregatedEvents(
      timeline,
      RelationshipTypes.reaction,
    );

    final threadChildren = event.aggregatedEvents(
      timeline,
      RelationshipTypes.thread,
    );
    final isEdited = event.hasAggregatedEvents(
      timeline,
      RelationshipTypes.edit,
    );

    // Messenger (Nachrichten-Menü): Reaktionen gibt es im Menü, nicht mehr
    // als eingeschobene Zeile unter der ausgewählten Blase.
    final showReactionPicker =
        singleSelected &&
        this.onContextMenu == null &&
        event.room.canSendDefaultMessages;

    final enterThread = this.enterThread;
    // Messenger (Nachrichten-Menü): Auswahl ändert die Uhrzeit nicht mehr.
    final onContextMenu = this.onContextMenu;
    final showDetailedTime = selected && onContextMenu == null;
    final sender = event.senderFromMemoryOrFallback;
    final foreignSpeaker =
        ForeignTable.isSpeakerEvent(event) &&
        !ForeignTable.isGhost(event.senderId) &&
        ForeignTable.isTable(event.room, timeline.events);

    final wallpaperTextShadow = !wallpaperMode
        ? null
        : [
            Shadow(
              offset: Offset(0.0, 0.0),
              blurRadius: 2,
              color: theme.colorScheme.surface,
            ),
          ];
    final eventStateTextColor = theme.colorScheme.onSurface;

    return Center(
      child: SwipeToReply(
        key: ValueKey(event.transactionId ?? event.eventId),
        rightToLeft: AppSettings.swipeRightToLeftToReply.value,
        onReply: onSwipe,
        child: Container(
          // Messenger: keine Höchstbreite der Zeile (FluffyChat: 760 px
          // mittig), sonst enden die Blasen auf breiten Fenstern weit vom Rand.
          padding: EdgeInsets.only(
            left: 8.0,
            right: 8.0,
            top: nextEventSameSender ? 1.0 : 8.0,
            bottom: previousEventSameSender || previousEvent == null
                ? 1.0
                : 8.0,
          ),
          // Messenger (Bewegung): die ganze Zeile (Blase, Uhrzeit,
          // Reaktionen) wächst herein, nicht nur die Blase.
          child: _AnimateIn(
            key: ValueKey(event.transactionId ?? event.eventId),
            animateIn: animateIn,
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: ownMessage ? .end : .start,
              children: <Widget>[
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      top: 0,
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: InkWell(
                        hoverColor: longPressSelect ? Colors.transparent : null,
                        enableFeedback: !selected,
                        onTap: longPressSelect || onContextMenu != null
                            ? null
                            : () => onSelect(event),
                        borderRadius: BorderRadius.circular(
                          AppConfig.borderRadius / 2,
                        ),
                        // Messenger (Bewegung): Auswahl und Sprung-Markierung
                        // blenden die Farbe ein und aus.
                        child: TweenAnimationBuilder<Color?>(
                          tween: ColorTween(
                            end: theme.colorScheme.secondaryContainer.withAlpha(
                              selected || highlightMarker ? 128 : 0,
                            ),
                          ),
                          duration: Motion.of(context, Motion.medium),
                          curve: Motion.curve,
                          builder: (context, color, _) => Material(
                            borderRadius: BorderRadius.circular(
                              AppConfig.borderRadius / 2,
                            ),
                            color: color,
                          ),
                        ),
                      ),
                    ),
                    Row(
                      crossAxisAlignment: .start,
                      mainAxisAlignment: rowMainAxisAlignment,
                      children: [
                        // Messenger (Bewegung): der Auswahlkreis kommt und geht
                        // mit Blenden, das Häkchen springt hinein.
                        MotionSwitcher(
                          child: longPressSelect && !event.redacted
                              ? SizedBox(
                                  key: const ValueKey('select'),
                                  height: avatarSize,
                                  width: avatarSize,
                                  child: IconButton(
                                    padding: EdgeInsets.zero,
                                    tooltip: L10n.of(context).select,
                                    icon: MotionSwitcher(
                                      child: Icon(
                                        selected
                                            ? Icons.check_circle
                                            : Icons.circle_outlined,
                                        key: ValueKey(selected),
                                      ),
                                    ),
                                    onPressed: () => onSelect(event),
                                  ),
                                )
                              : nextEventSameSender || ownMessage
                              ? const SizedBox(
                                  key: ValueKey('space'),
                                  width: avatarSize,
                                )
                              : FutureBuilder<User?>(
                                  key: const ValueKey('avatar'),
                                  future: event.fetchSenderUser(),
                                  builder: (context, snapshot) {
                                    final user = snapshot.data ?? sender;
                                    return Avatar(
                                      mxContent: user.avatarUrl,
                                      name: user.calcCleanDisplayname(),
                                      onTap: () => showMemberActionsPopupMenu(
                                        context: context,
                                        user: user,
                                        onMention: onMention,
                                      ),
                                      size: avatarSize,
                                      presenceUserId: user.stateKey,
                                      presenceBackgroundColor: wallpaperMode
                                          ? Colors.transparent
                                          : null,
                                    );
                                  },
                                ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: .start,
                            mainAxisSize: .min,
                            children: [
                              Padding(
                                padding: EdgeInsets.only(left: 8.0),
                                child: Row(
                                  mainAxisAlignment: ownMessage ? .end : .start,
                                  children: [
                                    if (sender.powerLevel.role !=
                                            PowerLevelRole.user &&
                                        !nextEventSameSender &&
                                        !ownMessage &&
                                        !event.room.isDirectChat)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 2.0,
                                        ),
                                        child: Icon(
                                          sender.powerLevel.role ==
                                                  PowerLevelRole.moderator
                                              ? Icons.add_moderator_outlined
                                              : Icons.admin_panel_settings,
                                          size: 14,
                                          color: theme
                                              .colorScheme
                                              .onPrimaryContainer,
                                        ),
                                      ),
                                    if ((!nextEventSameSender) && !ownMessage)
                                      FutureBuilder<User?>(
                                        future: event.fetchSenderUser(),
                                        builder: (context, snapshot) {
                                          // Messenger (Präsentation in
                                          // fremden Gruppen): eine
                                          // weitergeleitete Nachricht der
                                          // Spielleitung heißt „SL“.
                                          final displayname = foreignSpeaker
                                              ? ForeignTable.speaker
                                              : snapshot.data
                                                        ?.calcCleanDisplayname() ??
                                                    sender
                                                        .calcCleanDisplayname();
                                          return ConstrainedBox(
                                            constraints: BoxConstraints(
                                              maxWidth: 200,
                                            ),
                                            child: Text(
                                              displayname,
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                color: event.room.isDirectChat
                                                    ? Colors.transparent
                                                    : (theme.brightness ==
                                                              Brightness.light
                                                          ? displayname
                                                                .colorScheme
                                                                .primary
                                                          : displayname
                                                                .colorScheme
                                                                .primaryContainer),
                                                fontSize: 11,
                                                shadows: event.room.isDirectChat
                                                    ? null
                                                    : wallpaperTextShadow,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          );
                                        },
                                      ),
                                  ],
                                ),
                              ),

                              Container(
                                alignment: alignment,
                                padding: const EdgeInsets.only(left: 8),
                                // Messenger (Nachrichten-Menü): Knöpfe beim Überfahren.
                                child: MessageHoverActions(
                                  enabled:
                                      onContextMenu != null &&
                                      !longPressSelect &&
                                      !PlatformInfos.isMobile,
                                  ownMessage: ownMessage,
                                  onReact: (position) => onContextMenu!(
                                    MessageMenuAnchor(
                                      position: position,
                                      ownMessage: ownMessage,
                                    ),
                                    reactionsOnly: true,
                                  ),
                                  onMore: (position) => onContextMenu!(
                                    MessageMenuAnchor(
                                      position: position,
                                      ownMessage: ownMessage,
                                    ),
                                  ),
                                  child: Builder(
                                    builder: (bubbleContext) => GestureDetector(
                                      onDoubleTap:
                                          AppSettings.doubleTapToReact.value &&
                                              event.room.canSendDefaultMessages
                                          ? () {
                                              HapticFeedback.lightImpact();
                                              final emoji = AppSettings
                                                  .doubleTapReaction
                                                  .value;
                                              final existingReaction = event
                                                  .aggregatedEvents(
                                                    timeline,
                                                    RelationshipTypes.reaction,
                                                  )
                                                  .firstWhereOrNull(
                                                    (e) =>
                                                        e.senderId ==
                                                            event
                                                                .room
                                                                .client
                                                                .userID &&
                                                        e.content
                                                                .tryGetMap<
                                                                  String,
                                                                  Object?
                                                                >('m.relates_to')
                                                                ?.tryGet<
                                                                  String
                                                                >('key') ==
                                                            emoji,
                                                  );
                                              if (existingReaction != null) {
                                                existingReaction.redactEvent();
                                              } else {
                                                event.room.sendReaction(
                                                  event.eventId,
                                                  emoji,
                                                );
                                              }
                                            }
                                          : null,
                                      onLongPress:
                                          longPressSelect ||
                                              onContextMenu != null
                                          ? null
                                          : () {
                                              HapticFeedback.heavyImpact();
                                              onSelect(event);
                                            },
                                      // Messenger (Nachrichten-Menü): langes Drücken und
                                      // Rechtsklick öffnen das Menü der Nachricht.
                                      onLongPressStart:
                                          longPressSelect ||
                                              onContextMenu == null
                                          ? null
                                          : (details) => onContextMenu(
                                              MessageMenuAnchor.ofBubble(
                                                bubbleContext,
                                                details.globalPosition,
                                                touch: PlatformInfos.isMobile,
                                                ownMessage: ownMessage,
                                              ),
                                            ),
                                      onSecondaryTapUp:
                                          longPressSelect ||
                                              onContextMenu == null
                                          ? null
                                          : (details) => onContextMenu(
                                              MessageMenuAnchor.ofBubble(
                                                bubbleContext,
                                                details.globalPosition,
                                                touch: false,
                                                ownMessage: ownMessage,
                                              ),
                                            ),
                                      child: RepaintBoundary(
                                        // Messenger (Bewegung): Farbe (Fehler)
                                        // und Ecken (neue Nachbarn) gleiten.
                                        child: AnimatedContainer(
                                          duration: Motion.of(
                                            context,
                                            Motion.fast,
                                          ),
                                          curve: Motion.curve,
                                          decoration: BoxDecoration(
                                            color: noBubble
                                                ? color.withAlpha(0)
                                                : color,
                                            borderRadius: borderRadius,
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: BubbleBackground(
                                            colors: colors,
                                            ignore:
                                                noBubble ||
                                                !ownMessage ||
                                                MediaQuery.highContrastOf(
                                                  context,
                                                ),
                                            scrollController: scrollController,
                                            child: Container(
                                              decoration: BoxDecoration(
                                                borderRadius:
                                                    BorderRadius.circular(
                                                      AppConfig.borderRadius,
                                                    ),
                                              ),
                                              constraints: BoxConstraints(
                                                maxWidth:
                                                    FluffyThemes.bubbleMaxWidth(
                                                      timelineWidth,
                                                    ),
                                              ),
                                              child: Column(
                                                mainAxisSize: .min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: <Widget>[
                                                  if (event.inReplyToEventId(
                                                        includingFallback:
                                                            false,
                                                      ) !=
                                                      null)
                                                    FutureBuilder<Event?>(
                                                      future: event
                                                          .getReplyEvent(
                                                            timeline,
                                                          ),
                                                      builder:
                                                          (
                                                            BuildContext
                                                            context,
                                                            snapshot,
                                                          ) {
                                                            final replyEvent =
                                                                snapshot.hasData
                                                                ? snapshot.data!
                                                                : Event(
                                                                    eventId:
                                                                        event
                                                                            .inReplyToEventId() ??
                                                                        EventId(
                                                                          '\$fake_event_id',
                                                                        ),
                                                                    content: {
                                                                      'msgtype':
                                                                          'm.text',
                                                                      'body':
                                                                          '...',
                                                                    },
                                                                    senderId: event
                                                                        .senderId,
                                                                    type:
                                                                        'm.room.message',
                                                                    room: event
                                                                        .room,
                                                                    status:
                                                                        EventStatus
                                                                            .sent,
                                                                    originServerTs:
                                                                        DateTime.now(),
                                                                  );
                                                            return Padding(
                                                              padding:
                                                                  const EdgeInsets.only(
                                                                    left: 16,
                                                                    right: 16,
                                                                    top: 8,
                                                                  ),
                                                              child: Material(
                                                                color: Colors
                                                                    .transparent,
                                                                borderRadius:
                                                                    ReplyContent
                                                                        .borderRadius,
                                                                child: InkWell(
                                                                  borderRadius:
                                                                      ReplyContent
                                                                          .borderRadius,
                                                                  onTap: () =>
                                                                      scrollToEventId(
                                                                        replyEvent
                                                                            .eventId,
                                                                      ),
                                                                  child: AbsorbPointer(
                                                                    child: ReplyContent(
                                                                      replyEvent,
                                                                      ownMessage:
                                                                          ownMessage,
                                                                      timeline:
                                                                          timeline,
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            );
                                                          },
                                                    ),
                                                  MessageContent(
                                                    displayEvent,
                                                    timelineWidth:
                                                        timelineWidth,
                                                    textColor: textColor,
                                                    linkColor: linkColor,
                                                    onInfoTab: onInfoTab,
                                                    borderRadius: borderRadius,
                                                    timeline: timeline,
                                                    selected: selected,
                                                    bigEmojis: bigEmojis,
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              // Messenger (Bewegung): die Reaktionen bleiben
                              // im Baum, damit auch die erste aufspringt
                              // (message_reactions.dart); die Zeile wächst.
                              MotionSize(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  alignment: ownMessage
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  padding: hasReactions
                                      ? EdgeInsets.only(
                                          top: 1.0,
                                          left: 8.0,
                                          right: ownMessage ? 0 : 12.0,
                                        )
                                      : EdgeInsets.zero,
                                  child: MessageReactions(event, timeline),
                                ),
                              ),
                              // Messenger (Bewegung): die Statuszeile wechselt ohne
                              // Breitenbewegung (das Aufklappen wirkte unruhig,
                              // auch wenn die Uhrzeit an der vorigen Nachricht
                              // verschwindet); nur das Häkchen blendet zu zweien.
                              Row(
                                mainAxisAlignment: ownMessage ? .end : .start,
                                children: [
                                  const SizedBox(width: 8),
                                  if (networkBadge != null &&
                                      (displayTime ||
                                          !previousEventSameSender ||
                                          showDetailedTime))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 4),
                                      child: networkBadge,
                                    ),
                                  ?(event.status.isSent &&
                                          (displayTime ||
                                              !previousEventSameSender ||
                                              showDetailedTime)
                                      ? Row(
                                          mainAxisSize: .min,
                                          children: [
                                            // Messenger (Nachrichten-Menü):
                                            // volles Datum als Tooltip statt
                                            // bei Auswahl.
                                            Tooltip(
                                              message: event.originServerTs
                                                  .localizedDetailedTime(
                                                    context,
                                                  ),
                                              child: Text(
                                                ' ${showDetailedTime ? event.originServerTs.localizedDetailedTime(context) : event.originServerTs.localizedTimeOfDay(context)}',
                                                style: TextStyle(
                                                  color: eventStateTextColor,
                                                  fontSize: 11,
                                                  shadows: wallpaperTextShadow,
                                                ),
                                              ),
                                            ),
                                            // Messenger: Häkchen an eigenen
                                            // Nachrichten, eins für gesendet,
                                            // zwei (farbig) für gelesen.
                                            if (ownMessage) ...[
                                              const SizedBox(width: 3),
                                              MotionSwitcher(
                                                child: isReadByOthers(event)
                                                    ? Icon(
                                                        Icons.done_all,
                                                        key: const ValueKey(
                                                          'read',
                                                        ),
                                                        size: 14,
                                                        color: theme
                                                            .colorScheme
                                                            .primary,
                                                        semanticLabel: L10n.of(
                                                          context,
                                                        ).chatMessageReadSemantic,
                                                      )
                                                    : Icon(
                                                        Icons.done,
                                                        key: const ValueKey(
                                                          'sent',
                                                        ),
                                                        size: 14,
                                                        color:
                                                            eventStateTextColor,
                                                        semanticLabel: L10n.of(
                                                          context,
                                                        ).chatMessageSentSemantic,
                                                      ),
                                              ),
                                            ],
                                          ],
                                        )
                                      : null),
                                  // Messenger: Flamme an „Nach dem Lesen
                                  // löschen“-Nachrichten, bis sie weg sind.
                                  if (ownMessage &&
                                      DeleteOnReadMark.shows(event))
                                    const DeleteOnReadMark(),
                                  ?(isEdited
                                      ? Text(
                                          ' ${L10n.of(context).edited}',
                                          style: TextStyle(
                                            color: eventStateTextColor,
                                            fontSize: 11,
                                            shadows: wallpaperTextShadow,
                                          ),
                                        )
                                      : null),
                                  ?(event.status == EventStatus.error
                                      ? Row(
                                          mainAxisSize: .min,
                                          children: [
                                            Text(
                                              ' ${L10n.of(context).couldNotBeSent} ',
                                              style: TextStyle(
                                                fontSize: 11,
                                                color: theme.colorScheme.error,
                                                shadows: wallpaperTextShadow,
                                              ),
                                            ),
                                            Icon(
                                              Icons.error_outlined,
                                              size: 14,
                                              color: theme.colorScheme.error,
                                              shadows: wallpaperTextShadow,
                                            ),
                                          ],
                                        )
                                      : null),
                                  ?(event.status == EventStatus.sending
                                      ? Row(
                                          mainAxisSize: .min,
                                          children: [
                                            Text(
                                              '${switch (event.fileSendingStatus) {
                                                null => L10n.of(context).sending,
                                                FileSendingStatus.generatingThumbnail => L10n.of(context).generatingThumbnail,
                                                FileSendingStatus.encrypting => L10n.of(context).encrypting,
                                                FileSendingStatus.uploading => L10n.of(context).uploading,
                                              }} ',
                                              style: TextStyle(
                                                color: eventStateTextColor,
                                                fontSize: 11,
                                                shadows: wallpaperTextShadow,
                                              ),
                                            ),
                                            const SizedBox.square(
                                              dimension: 11,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 1,
                                              ),
                                            ),
                                          ],
                                        )
                                      : null),
                                ],
                              ),
                              Align(
                                alignment: ownMessage
                                    ? Alignment.bottomRight
                                    : Alignment.bottomLeft,
                                child: AnimatedSize(
                                  duration: FluffyThemes.animationDuration,
                                  curve: FluffyThemes.animationCurve,
                                  child: showReactionPicker
                                      ? Padding(
                                          padding: const EdgeInsets.all(4.0),
                                          child: Material(
                                            elevation: 4,
                                            borderRadius: BorderRadius.circular(
                                              AppConfig.borderRadius,
                                            ),
                                            shadowColor: theme
                                                .colorScheme
                                                .surface
                                                .withAlpha(128),
                                            child: SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: Row(
                                                mainAxisSize: .min,
                                                children: [
                                                  ...AppConfig.defaultReactions.map(
                                                    (emoji) => IconButton(
                                                      padding: EdgeInsets.zero,
                                                      icon: Center(
                                                        child: Opacity(
                                                          opacity:
                                                              sentReactions
                                                                  .contains(
                                                                    emoji,
                                                                  )
                                                              ? 0.33
                                                              : 1,
                                                          child: Text(
                                                            emoji,
                                                            style:
                                                                const TextStyle(
                                                                  fontSize: 20,
                                                                ),
                                                            textAlign: TextAlign
                                                                .center,
                                                          ),
                                                        ),
                                                      ),
                                                      onPressed:
                                                          sentReactions
                                                              .contains(emoji)
                                                          ? null
                                                          : () {
                                                              onSelect(event);
                                                              event.room
                                                                  .sendReaction(
                                                                    event
                                                                        .eventId,
                                                                    emoji,
                                                                  );
                                                            },
                                                    ),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(
                                                      Icons
                                                          .add_reaction_outlined,
                                                    ),
                                                    tooltip: L10n.of(
                                                      context,
                                                    ).customReaction,
                                                    onPressed: () async {
                                                      final emoji = await showAdaptiveBottomSheet<String>(
                                                        context: context,
                                                        builder: (context) => Scaffold(
                                                          appBar: AppBar(
                                                            title: Text(
                                                              L10n.of(
                                                                context,
                                                              ).customReaction,
                                                            ),
                                                            leading: CloseButton(
                                                              onPressed: () =>
                                                                  Navigator.of(
                                                                    context,
                                                                  ).pop(null),
                                                            ),
                                                          ),
                                                          body: SizedBox(
                                                            height:
                                                                double.infinity,
                                                            child: DefaultTabController(
                                                              length: 2,
                                                              child: Column(
                                                                children: [
                                                                  TabBar(
                                                                    tabs: [
                                                                      Tab(
                                                                        text: L10n.of(
                                                                          context,
                                                                        ).emojis,
                                                                      ),
                                                                      Tab(
                                                                        text: L10n.of(
                                                                          context,
                                                                        ).stickers,
                                                                      ),
                                                                    ],
                                                                  ),
                                                                  Expanded(
                                                                    child: TabBarView(
                                                                      children: [
                                                                        // Messenger: upstream-PR #3450.
                                                                        EmojiPickerDialog(
                                                                          onEmojiSelected:
                                                                              (
                                                                                _,
                                                                                emoji,
                                                                              ) =>
                                                                                  Navigator.of(
                                                                                    context,
                                                                                  ).pop(
                                                                                    emoji.emoji,
                                                                                  ),
                                                                          backgroundColor:
                                                                              Colors.transparent,
                                                                          initCategory:
                                                                              Category.SMILEYS,
                                                                        ),
                                                                        StickerPickerDialog(
                                                                          room:
                                                                              event.room,
                                                                          usage:
                                                                              ImagePackUsage.emoticon,
                                                                          onSelected:
                                                                              (
                                                                                sticker,
                                                                              ) =>
                                                                                  Navigator.of(
                                                                                    context,
                                                                                  ).pop(
                                                                                    sticker.url.toString(),
                                                                                  ),
                                                                        ),
                                                                      ],
                                                                    ),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      );
                                                      if (emoji == null) {
                                                        return;
                                                      }
                                                      if (sentReactions
                                                          .contains(emoji)) {
                                                        return;
                                                      }
                                                      onSelect(event);

                                                      await event.room
                                                          .sendReaction(
                                                            event.eventId,
                                                            emoji,
                                                          );
                                                    },
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    // Messenger (Nachrichten-Menü): in der Mehrfachauswahl
                    // schaltet Tippen auf die Zeile die Auswahl um.
                    if (longPressSelect &&
                        onContextMenu != null &&
                        !event.redacted)
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onSelect(event),
                        ),
                      ),
                  ],
                ),
                if (enterThread != null)
                  AnimatedSize(
                    duration: FluffyThemes.animationDuration,
                    curve: FluffyThemes.animationCurve,
                    alignment: Alignment.bottomCenter,
                    child: threadChildren.isEmpty
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(
                              top: 2.0,
                              bottom: 8.0,
                              left: avatarSize + 8,
                            ),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: FluffyThemes.columnWidth * 1.5,
                              ),
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  foregroundColor:
                                      theme.colorScheme.onSecondaryContainer,
                                  backgroundColor:
                                      theme.colorScheme.secondaryContainer,
                                ),
                                onPressed: () => enterThread(event.eventId),
                                icon: const Icon(Icons.message),
                                label: Text(
                                  '${L10n.of(context).countReplies(threadChildren.length)} | ${L10n.of(context).senderMessage(threadChildren.first.senderId == event.room.client.userID ? L10n.of(context).you : threadChildren.first.senderFromMemoryOrFallback.calcCleanDisplayname(), threadChildren.first.calcLocalizedBody(MatrixLocals(L10n.of(context))))}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                  ),
                if (displayReadMarker) const ReadMarkerLine(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class BubbleBackground extends StatelessWidget {
  const BubbleBackground({
    super.key,
    required this.scrollController,
    required this.colors,
    required this.ignore,
    required this.child,
  });

  final ScrollController scrollController;
  final List<Color> colors;
  final bool ignore;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (ignore) return child;
    return CustomPaint(
      painter: BubblePainter(
        repaint: scrollController,
        colors: colors,
        context: context,
      ),
      child: child,
    );
  }
}

class BubblePainter extends CustomPainter {
  BubblePainter({
    required this.context,
    required this.colors,
    required super.repaint,
  });

  final BuildContext context;
  final List<Color> colors;
  ScrollableState? _scrollable;

  @override
  void paint(Canvas canvas, Size size) {
    final scrollable = _scrollable ??= Scrollable.of(context);
    final scrollableBox = scrollable.context.findRenderObject() as RenderBox;
    final scrollableRect = Offset.zero & scrollableBox.size;
    final bubbleBox = context.findRenderObject() as RenderBox;

    final origin = bubbleBox.localToGlobal(
      Offset.zero,
      ancestor: scrollableBox,
    );
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        scrollableRect.topCenter,
        scrollableRect.bottomCenter,
        colors,
        [0.0, 1.0],
        TileMode.clamp,
        Matrix4.translationValues(-origin.dx, -origin.dy, 0.0).storage,
      );
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(BubblePainter oldDelegate) {
    final scrollable = Scrollable.of(context);
    final oldScrollable = _scrollable;
    _scrollable = scrollable;
    return scrollable.position != oldScrollable?.position;
  }
}

/// Messenger (Bewegung): eine neue oder gerade gesendete Nachricht wächst
/// herein und blendet dabei auf. Nur wenn [animateIn] beim ersten Bauen
/// gesetzt ist (die neueste Nachricht); beim Scrollen gebaute Zeilen stehen
/// sofort da. Der Aufbau bleibt danach gleich, damit nichts neu entsteht.
class _AnimateIn extends StatefulWidget {
  final bool animateIn;
  final Widget child;
  const _AnimateIn({required this.animateIn, required this.child, super.key});

  @override
  State<_AnimateIn> createState() => __AnimateInState();
}

class __AnimateInState extends State<_AnimateIn>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _animation;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    if (!widget.animateIn) return;
    final controller = _controller = AnimationController(vsync: this);
    _animation = CurvedAnimation(parent: controller, curve: Motion.curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = _controller;
    if (controller == null || _started) return;
    _started = true;
    controller.duration = Motion.of(context, Motion.medium);
    controller.forward();
  }

  @override
  void dispose() {
    _animation?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animation = _animation;
    if (animation == null) return widget.child;
    // Wie SizeTransition, nur ohne Schnitt, sobald alles da ist.
    return AnimatedBuilder(
      animation: animation,
      child: widget.child,
      builder: (context, child) => ClipRect(
        clipBehavior: animation.isCompleted ? Clip.none : Clip.hardEdge,
        child: Align(
          alignment: Alignment.topCenter,
          widthFactor: 1,
          heightFactor: animation.value,
          child: Opacity(opacity: animation.value, child: child),
        ),
      ),
    );
  }
}

/// Linie „Bis hierher gelesen“ zwischen gelesenen und neuen Nachrichten.
class ReadMarkerLine extends StatelessWidget {
  const ReadMarkerLine({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Divider(color: theme.colorScheme.surfaceContainerHighest),
        ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 16.0),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppConfig.borderRadius / 3),
            color: theme.colorScheme.surface.withAlpha(128),
          ),
          child: Text(
            L10n.of(context).readUpToHere,
            style: const TextStyle(fontSize: 11),
          ),
        ),
        Expanded(
          child: Divider(color: theme.colorScheme.surfaceContainerHighest),
        ),
      ],
    );
  }
}
