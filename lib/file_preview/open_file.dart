import 'package:fluffychat/file_preview/file_kind.dart';
import 'package:fluffychat/file_preview/file_preview_page.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Messenger (Anhang-Vorschau): Tipp auf einen Dateianhang.
extension FilePreviewEvent on Event {
  String get attachmentFilename => content.tryGet<String>('filename') ?? body;

  /// Welche Ansicht der Anhang bekommt; [FilePreviewKind.none], wenn er zu
  /// groß ist oder es keine gibt.
  FilePreviewKind get filePreviewKind {
    final size = infoMap['size'];
    if (size is int && size > filePreviewMaxBytes) return FilePreviewKind.none;
    return filePreviewKindOf(
      filename: attachmentFilename,
      mimetype: infoMap.tryGet<String>('mimetype') ?? attachmentMimetype,
    );
  }

  /// Öffnet die Vorschau, sonst wie bisher den Speichern-Dialog.
  Future<void> openFile(BuildContext context) async {
    final kind = filePreviewKind;
    if (kind == FilePreviewKind.none) return saveFile(context);
    await showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) => FilePreviewPage(this, kind: kind),
    );
  }
}
