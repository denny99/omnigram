// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/notification_reply.dart';
import 'package:fluffychat/utils/notifications/notification_avatar_extension.dart';
import 'package:fluffychat/utils/notifications/notification_background_handler.dart';
import 'package:fluffychat/utils/notifications/push_helper.dart';
import 'package:fluffychat/utils/plain_text_body.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/app_dialog.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:fluffychat/widgets/incoming_call_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:universal_html/html.dart' as html;

final html.AudioElement _audioPlayer = html.AudioElement()
  ..src = 'assets/assets/sounds/notification.mp3'
  ..load();

Future<void> showLocalNotification(
  Event event, {
  required BuildContext context,
  // Messenger: alle Räume eines offenen Personen-Chats (MatrixState.activeRoomIds).
  required Set<String> activeRoomIds,
  required void Function(Client client) setActiveClient,
}) async {
  if (event.type == RtcNotificationContent.eventType &&
      event.tryParseRtcNotificationContent()?.notificationType == .ring) {
    final dialogContext =
        FluffyChatApp.router.routerDelegate.navigatorKey.currentContext ??
        context;
    // Messenger (Dialog-Stil): über den gemeinsamen Dialog-Helfer.
    showAppDialog<bool>(
      context: dialogContext,
      builder: (_) => IncomingCallDialog(event: event),
    ).then((joinCall) {
      if (joinCall != true) return;
      if (!dialogContext.mounted) return;
      setActiveClient(event.room.client);
      FluffyChatApp.router.go('/rooms/${event.room.id}?action=call');
    });
  }

  if (kIsWeb &&
      WebFlutterLocalNotificationsPlugin().permissionStatus != .granted) {
    return;
  }

  // Messenger: alte technische Hinweise der Mail-Bridge.
  if (event.isHiddenBridgeNotice) return;
  // Messenger (Präsentationsmodus): Bühne, Tisch-State und Vorschläge.
  if (isHiddenPresentationType(event.type)) return;

  final l10n = L10n.of(context);
  final client = event.room.client;
  final roomId = event.room.id;
  // Messenger: auch jeder Raum eines offenen Personen-Chats.
  if (activeRoomIds.contains(roomId)) {
    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      return;
    }
  }

  // Messenger: Raumname ohne Bridge-Bots.
  final title = event.room.getDisplayNameWithoutBots(MatrixLocals(l10n));
  var body = event.calcLocalizedPlainText(
    MatrixLocals(l10n),
    hideReply: true,
    hideEdit: true,
    removeMarkdown: true,
  );
  if (!event.room.isDirectChat) {
    final sender =
        await event.fetchSenderUser() ?? event.senderFromMemoryOrFallback;
    body = l10n.senderMessage(sender.calcCleanDisplayname(), body);
  }
  final avatarUrl = event.room.avatar;

  const size = 128;
  const thumbnailMethod = ThumbnailMethod.crop;

  if (kIsWeb && avatarUrl != null) {
    // Pre-cache so that we can later just set the thumbnail uri as icon:
    try {
      await client.downloadMxcCached(
        avatarUrl,
        width: size,
        height: size,
        thumbnailMethod: thumbnailMethod,
        isThumbnail: true,
        rounded: true,
      );
    } catch (e, s) {
      Logs().d('Unable to pre-download avatar for web notification', e, s);
    }
  }

  final id = PlatformInfos.isMacOS || PlatformInfos.isIOS || PlatformInfos.isWeb
      ? '${client.clientName}_${roomId}_${event.eventId}'.hashCode
      : '${client.clientName}_$roomId'.hashCode;

  final desktopAvatarPath = PlatformInfos.isLinux || PlatformInfos.isWindows
      ? await client.getNotificationAvatarPath(avatarUrl)
      : null;

  final payload = FluffyChatPushPayload(
    client.clientName,
    event.room.id,
    event.eventId,
  ).toString();

  if (kIsWeb && AppSettings.webNotificationSound.value) _audioPlayer.play();

  await FlutterLocalNotificationsPlugin().show(
    id: id,
    title: title,
    body: body,
    notificationDetails: NotificationDetails(
      linux: LinuxNotificationDetails(
        sound: ThemeLinuxSound('message-new-instant'),
        category: LinuxNotificationCategory.imReceived,
        icon: desktopAvatarPath == null
            ? null
            : FilePathLinuxIcon(desktopAvatarPath),
        actions: switch (event.type) {
          EventTypes.Message || EventTypes.Encrypted || EventTypes.Sticker => [
            LinuxNotificationAction(
              key: FluffyChatNotificationActions.markAsRead.name,
              label: l10n.markAsRead,
            ),
            LinuxNotificationAction(
              key: FluffyChatNotificationActions.mute.name,
              label: l10n.mute,
            ),
          ],
          RtcNotificationContent.eventType => [
            LinuxNotificationAction(
              key: FluffyChatNotificationActions.enterCall.name,
              label: l10n.enterCall,
            ),
          ],
          _ => [],
        },
      ),
      windows: WindowsNotificationDetails(
        timestamp: event.originServerTs,
        header: WindowsHeader(
          id: '${client.clientName}_$roomId',
          title: title,
          arguments: payload,
        ),
        images: [
          if (desktopAvatarPath != null)
            WindowsImage(
              Uri.file(desktopAvatarPath, windows: true),
              altText: title,
              placement: WindowsImagePlacement.appLogoOverride,
              crop: WindowsImageCrop.circle,
            ),
        ],
      ),
      macOS: DarwinNotificationDetails(
        attachments: await client
            .getIosNotificationAvatar(event.room.avatar)
            .then(
              (avatarPath) => avatarPath == null
                  ? null
                  : [
                      DarwinNotificationAttachment(
                        avatarPath,
                        identifier: 'image',
                      ),
                    ],
            ),

        // Messenger: die Zahl am Dock setzt nur _updateDockBadge (matrix.dart)
        // nach jedem Sync. Hier mitgegeben, kam sie mit dem Avatar-Laden zu
        // spät und überschrieb die 0 nach dem Lesen („1“ ohne ungelesenen Chat).
        threadIdentifier: '${client.clientName}_$roomId',
        categoryIdentifier: switch (event.type) {
          EventTypes.Message ||
          EventTypes.Encrypted ||
          EventTypes.Sticker => messageNotificationCategoryId,
          _ => null,
        },
      ),
      web: WebNotificationDetails(
        renotify: true,
        iconUrl: kIsWeb
            ? await avatarUrl?.getThumbnailUri(
                client,
                width: size,
                height: size,
                method: thumbnailMethod,
              )
            : null,
        timestamp: event.originServerTs,
        // Relative to the document base, so it also works under a subpath:
        badgeUrl: Uri.parse('icons/notification-badge.png'),
        actions: switch (event.type) {
          EventTypes.Message || EventTypes.Encrypted || EventTypes.Sticker => [
            WebNotificationAction(
              action: FluffyChatNotificationActions.markAsRead.name,
              title: l10n.markAsRead,
            ),
            WebNotificationAction(
              action: FluffyChatNotificationActions.mute.name,
              title: l10n.mute,
            ),
          ],
          RtcNotificationContent.eventType => [
            WebNotificationAction(
              action: FluffyChatNotificationActions.enterCall.name,
              title: l10n.enterCall,
            ),
          ],
          _ => [],
        },
      ),
    ),
    payload: payload,
  );
}
