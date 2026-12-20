import 'dart:io';
import 'dart:ui' as ui;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

// Messenger (Medium kopieren): Bilder und Dateien einer Nachricht in die
// Zwischenablage. Bilder gehen als Bild hinein (einfügbar in Chats, Mails,
// Bildprogramme), alles andere als Datei. Dateien nimmt die Zwischenablage
// nur am Desktop (Plugin `pasteboard`). Unter Android bräuchte das Plugin
// einen FileProvider `<paket>.provider`, den die App nicht hat.

/// Ob sich ein Medium der Art [messageType] hier kopieren lässt.
bool canCopyMedia(String messageType) => switch (messageType) {
  MessageTypes.Image || MessageTypes.Sticker => !PlatformInfos.isAndroid,
  MessageTypes.Video ||
  MessageTypes.Audio ||
  MessageTypes.File => PlatformInfos.isDesktop,
  _ => false,
};

/// Beschriftung im Menü, je nach Art des Mediums.
String copyMediaLabel(L10n l10n, String messageType) => switch (messageType) {
  MessageTypes.Image => l10n.copyImage,
  MessageTypes.Sticker => l10n.copySticker,
  MessageTypes.Video => l10n.copyVideo,
  MessageTypes.Audio => l10n.copyAudio,
  _ => l10n.copyFile,
};

/// Ob [file] als Bild statt als Datei kopiert wird. GIFs bleiben am Desktop
/// Dateien, sonst ginge die Bewegung verloren; unter Linux schreibt das Plugin
/// keine Bilder.
@visibleForTesting
bool copiesAsImage(MatrixFile file) =>
    file.mimeType.startsWith('image/') &&
    !PlatformInfos.isLinux &&
    !(PlatformInfos.isDesktop && file.mimeType == 'image/gif');

/// Dateiname ohne Ordner und ohne Zeichen, die Dateisysteme nicht mögen; der
/// Name kommt vom Absender. Auch für „Mit anderer App öffnen“.
String safeFileName(String name) {
  final safe = name.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_').trim();
  return safe.replaceAll('.', '').isEmpty ? 'file' : safe;
}

/// Legt [file] in die Zwischenablage; wirft, wenn das nicht geht.
Future<void> copyMediaToClipboard(MatrixFile file) async {
  if (copiesAsImage(file)) {
    final png = await _asPng(file);
    if (png != null) return Pasteboard.writeImage(png);
  }
  if (!PlatformInfos.isDesktop) {
    throw UnsupportedError('Cannot copy ${file.mimeType} to the clipboard');
  }
  // Die Zwischenablage merkt sich nur den Pfad: die Datei bleibt liegen, bis
  // die nächste kopiert wird.
  final dir = Directory(
    p.join((await getTemporaryDirectory()).path, 'messenger-clipboard'),
  );
  if (await dir.exists()) await dir.delete(recursive: true);
  await dir.create(recursive: true);
  final target = File(p.join(dir.path, safeFileName(file.name)));
  await target.writeAsBytes(file.bytes, flush: true);
  if (!await Pasteboard.writeFiles([target.path])) {
    throw const FileSystemException('Cannot copy file to the clipboard');
  }
}

/// [file] als PNG, das jede Plattform annimmt; `null`, wenn Flutter das Bild
/// nicht lesen kann (etwa SVG).
Future<Uint8List?> _asPng(MatrixFile file) async {
  if (file.mimeType == 'image/png') return file.bytes;
  try {
    final codec = await ui.instantiateImageCodec(file.bytes);
    final image = (await codec.getNextFrame()).image;
    codec.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data?.buffer.asUint8List();
  } catch (e, s) {
    Logs().w('Bild nicht als PNG lesbar', e, s);
    return null;
  }
}
