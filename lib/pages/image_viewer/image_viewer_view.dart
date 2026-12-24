// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/pointers_listener.dart';
import 'package:fluffychat/pages/image_viewer/video_player.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:fluffychat/widgets/zoomable_viewer.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'image_viewer.dart';

class ImageViewerView extends StatelessWidget {
  final ImageViewerController controller;

  const ImageViewerView(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    final onMedia = AppColors.of(context).onMedia;
    final iconButtonStyle = IconButton.styleFrom(
      backgroundColor: Colors.black.withAlpha(200),
      foregroundColor: onMedia,
    );
    // Messenger (Bildansicht): Esc schließt, wie ein Tipp daneben.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: Scaffold(
          // Messenger: fast deckend, sonst scheinen Chat und Kopfzeile durch.
          backgroundColor: Colors.black.withAlpha(230),
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            elevation: 0,
            leading: IconButton(
              style: iconButtonStyle,
              icon: const Icon(Icons.close),
              onPressed: Navigator.of(context).pop,
              color: onMedia,
              tooltip: L10n.of(context).close,
            ),
            backgroundColor: Colors.transparent,
            actions: [
              IconButton(
                style: iconButtonStyle,
                icon: const Icon(Icons.reply_outlined),
                onPressed: controller.forwardAction,
                color: onMedia,
                tooltip: L10n.of(context).share,
              ),
              const SizedBox(width: 8),
              IconButton(
                style: iconButtonStyle,
                icon: const Icon(Icons.download_outlined),
                onPressed: () => controller.saveFileAction(context),
                color: onMedia,
                tooltip: L10n.of(context).downloadFile,
              ),
              const SizedBox(width: 8),
              if (PlatformInfos.isMobile)
                // Use builder context to correctly position the share dialog on iPad
                Padding(
                  padding: const EdgeInsets.only(right: 8.0),
                  child: Builder(
                    builder: (context) => IconButton(
                      style: iconButtonStyle,
                      onPressed: () => controller.shareFileAction(context),
                      tooltip: L10n.of(context).share,
                      color: onMedia,
                      icon: Icon(Icons.adaptive.share_outlined),
                    ),
                  ),
                ),
            ],
          ),
          body: HoverBuilder(
            builder: (context, hovered) => Stack(
              children: [
                KeyboardListener(
                  focusNode: controller.focusNode,
                  // Messenger: Fokus gleich beim Öffnen, sonst kommen die
                  // Pfeiltasten nicht an.
                  autofocus: true,
                  onKeyEvent: controller.onKeyEvent,
                  child: PointersListener(
                    builder: (context, moreThanOnePointer) => PageView.builder(
                      // Messenger: Vergrößert verschiebt Wischen das Bild.
                      physics: !moreThanOnePointer && !controller.imageZoomed
                          ? BouncingScrollPhysics()
                          : NeverScrollableScrollPhysics(),
                      scrollDirection: Axis.horizontal,
                      controller: controller.pageController,
                      // Messenger: Pfeile aktualisieren und nachladen.
                      onPageChanged: controller.onPageChanged,
                      itemCount: controller.allEvents.length,
                      itemBuilder: (context, i) {
                        final event = controller.allEvents[i];
                        switch (event.messageType) {
                          case MessageTypes.Video:
                            return Padding(
                              padding: const EdgeInsets.only(top: 52.0),
                              child: Center(
                                child: GestureDetector(
                                  // Ignore taps to not go back here:
                                  onTap: () {},
                                  child: EventVideoPlayer(
                                    event,
                                    key: ValueKey(event.eventId),
                                  ),
                                ),
                              ),
                            );
                          case MessageTypes.Image:
                          case MessageTypes.Sticker:
                          default:
                            return ZoomableViewer(
                              key: ValueKey(event.eventId),
                              onZoomChanged: controller.onZoomChanged,
                              onInteractionEnd: controller.onInteractionEnds,
                              child: Center(
                                child: Hero(
                                  tag: event.eventId,
                                  child: GestureDetector(
                                    // Ignore taps to not go back here:
                                    onTap: () {},
                                    child: MxcImage(
                                      key: ValueKey(event.eventId),
                                      event: event,
                                      fit: BoxFit.contain,
                                      isThumbnail: false,
                                      animated: true,
                                    ),
                                  ),
                                ),
                              ),
                            );
                        }
                      },
                    ),
                  ),
                ),
                // Messenger: Pfeile blenden mit der Maus ein und aus.
                Align(
                  alignment: .centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: MotionPop(
                      visible: hovered && controller.canGoBack,
                      child: IconButton(
                        style: iconButtonStyle,
                        tooltip: L10n.of(context).previous,
                        icon: const Icon(Icons.keyboard_arrow_left_outlined),
                        onPressed: controller.prevImage,
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: .centerRight,
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: MotionPop(
                      visible: hovered && controller.canGoNext,
                      child: IconButton(
                        style: iconButtonStyle,
                        tooltip: L10n.of(context).next,
                        icon: const Icon(Icons.keyboard_arrow_right_outlined),
                        onPressed: controller.nextImage,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
