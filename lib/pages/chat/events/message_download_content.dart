// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/file_preview/file_kind.dart';
import 'package:fluffychat/file_preview/open_file.dart';
import 'package:fluffychat/pages/chat/events/file_send_status_indicator.dart';
import 'package:fluffychat/utils/file_description.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:flutter_linkify/flutter_linkify.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class MessageDownloadContent extends StatelessWidget {
  final Event event;
  final Color textColor;
  final Color linkColor;

  const MessageDownloadContent(
    this.event, {
    required this.textColor,
    required this.linkColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final filename = event.content.tryGet<String>('filename') ?? event.body;
    final filetype = (filename.contains('.')
        ? filename.split('.').last.toUpperCase()
        : event.content
                  .tryGetMap<String, Object?>('info')
                  ?.tryGet<String>('mimetype')
                  ?.toUpperCase() ??
              'UNKNOWN');
    final sizeString = event.sizeString ?? '?MB';
    final fileDescription = event.fileDescription;
    final fileSendingStatus = event.fileSendingStatus;
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      spacing: 8,
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(AppConfig.borderRadius / 2),
            // Messenger (Anhang-Vorschau): Tipp öffnet die Vorschau, wenn es
            // eine gibt, sonst wie bisher den Speichern-Dialog.
            onTap: () => event.openFile(context),
            child: Container(
              width: 400,
              padding: const EdgeInsets.all(16.0),
              child: Row(
                mainAxisSize: .min,
                spacing: 16,
                children: [
                  // Messenger (Bewegung): nach dem Hochladen blendet der
                  // Kreisel zum Herunterladen-Symbol über.
                  MotionSwitcher(
                    child: fileSendingStatus != null
                        ? FileSendStatusIndicator(
                            key: const ValueKey('sending'),
                            fileSendingStatus: fileSendingStatus,
                          )
                        : CircleAvatar(
                            key: const ValueKey('download'),
                            backgroundColor: textColor.withAlpha(32),
                            child: Icon(
                              _iconOf(event.filePreviewKind),
                              color: textColor,
                            ),
                          ),
                  ),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: .start,
                      mainAxisSize: .min,
                      children: [
                        Text(
                          filename,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: textColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          '$sizeString | $filetype',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textColor, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (fileDescription != null) ...[
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 16.0,
              vertical: 8.0,
            ),
            child: Linkify(
              text: fileDescription,
              textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
              style: TextStyle(
                color: textColor,
                fontSize: AppConfig.messageFontSize,
              ),
              options: const LinkifyOptions(humanize: false),
              linkStyle: TextStyle(
                color: linkColor,
                fontSize: AppConfig.messageFontSize,
                decoration: TextDecoration.underline,
                decorationColor: linkColor,
              ),
              onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
            ),
          ),
        ],
      ],
    );
  }
}

/// Messenger (Anhang-Vorschau): Symbol nach Ansicht; ohne Vorschau bleibt
/// es beim Herunterladen.
IconData _iconOf(FilePreviewKind kind) => switch (kind) {
  FilePreviewKind.pdf => Icons.picture_as_pdf_outlined,
  FilePreviewKind.delimited ||
  FilePreviewKind.spreadsheet => Icons.table_chart_outlined,
  FilePreviewKind.markdown ||
  FilePreviewKind.text ||
  FilePreviewKind.office => Icons.description_outlined,
  FilePreviewKind.none => Icons.file_download_outlined,
};
