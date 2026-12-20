import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';

/// Spielt die Stimme einer Antwort der Spielleitung (m.audio mit Block) im
/// Vollbild ab. Eine Schnittstelle, damit Tests ohne Abspieler auskommen.
abstract class StageVoice {
  Future<void> play(Event event);
  Future<void> stop();
  void dispose();
}

/// [StageVoice] mit just_audio, wie der Abspieler für Sprachnachrichten:
/// mobil und am Desktop aus einer Datei im Temp-Ordner, im Web als data-URI.
class JustAudioStageVoice implements StageVoice {
  AudioPlayer? _player;
  String? _playing;

  @override
  Future<void> play(Event event) async {
    await stop();
    _playing = event.eventId;
    try {
      final file = await event.downloadAndDecryptAttachment();
      if (_playing != event.eventId) return;
      final player = _player = AudioPlayer();
      if (kIsWeb) {
        await player.setAudioSource(
          AudioSource.uri(
            Uri.dataFromBytes(file.bytes, mimeType: file.mimeType),
          ),
        );
      } else {
        final dir = await getTemporaryDirectory();
        final path = '${dir.path}/stage_${event.eventId.hashCode}_${file.name}';
        await File(path).writeAsBytes(file.bytes);
        await player.setFilePath(path);
      }
      if (_playing != event.eventId) return;
      await player.play();
    } catch (e, s) {
      Logs().w('Bühne: Stimme nicht abgespielt', e, s);
    }
  }

  @override
  Future<void> stop() async {
    _playing = null;
    final p = _player;
    _player = null;
    await p?.stop();
    await p?.dispose();
  }

  @override
  void dispose() => stop();
}
