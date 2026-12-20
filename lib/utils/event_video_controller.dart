// Messenger: ein Video-Event laden (entschlüsselt im SDK) und einen
// VideoPlayerController dafür anlegen; im Web über eine data-URI, sonst über
// eine Datei im Temp-Ordner. Gemeinsam für den Videoplayer im Chat und den
// Clip auf der Präsentationsbühne.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

/// Lädt [event] und gibt einen (noch nicht initialisierten) Controller.
Future<VideoPlayerController> openEventVideo(
  Event event, {
  void Function(int progress)? onDownloadProgress,
}) async {
  final videoFile = await event.downloadAndDecryptAttachment(
    onDownloadProgress: onDownloadProgress,
  );
  if (kIsWeb) {
    return VideoPlayerController.networkUrl(
      Uri.dataFromBytes(videoFile.bytes, mimeType: videoFile.mimeType),
    );
  }
  final tempDir = await getTemporaryDirectory();
  final fileNameStr = event.attachmentMxcUrl?.pathSegments.last ?? event.body;
  final fileName = Uri.encodeComponent(fileNameStr);
  final file = File('${tempDir.path}/${fileName}_${videoFile.name}');
  if (await file.exists() == false) {
    await file.writeAsBytes(videoFile.bytes);
  }
  return VideoPlayerController.file(file);
}
