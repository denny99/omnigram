// Messenger (Präsentation): ein Clip auf der Bühne (`m.video` mit
// Szenen-Block), im Platz [StageSlot.scene]. Er spielt stumm (ein kleiner
// Knopf schaltet den Ton), mit `loop` immer wieder; sonst bleibt am Ende das
// Bild `after` stehen oder, ohne es, das letzte Bild des Clips.
//
// Entschlüsselt wird wie im Chat ([openEventVideo]). Kann die Plattform
// nicht abspielen (oder geht etwas schief), steht `after` oder das
// Vorschaubild des Clips.
//
// Beim Öffnen (nicht live): mit `after` steht gleich dieses Bild; ohne läuft
// der Clip einmal und hält am Ende (ein Clip mit `loop` läuft immer).
import 'dart:async';

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:fluffychat/utils/event_video_controller.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:video_player/video_player.dart';

/// Legt den Controller für einen Clip an (Standard: [openEventVideo]).
typedef StageVideoOpener = Future<VideoPlayerController> Function(Event video);

class StageClip extends StatefulWidget {
  final PresentationController controller;

  const StageClip({required this.controller, super.key});

  /// Für Tests: ersetzt [openEventVideo]; null = Standard.
  @visibleForTesting
  static StageVideoOpener? debugOpener;

  static const videoKey = ValueKey('stage-clip-video');
  static const posterKey = ValueKey('stage-clip-poster');
  static const afterKey = ValueKey('stage-clip-after');
  static const soundKey = ValueKey('stage-clip-sound');

  /// Szenen, deren Ton an ist: geteilt zwischen der Bühne im Chat und dem
  /// Vollbild, damit beide denselben Knopf zeigen.
  static final _soundOn = <String>{};

  /// Für Tests: alle Clips wieder stumm.
  @visibleForTesting
  static void debugResetSound() => _soundOn.clear();

  @override
  State<StageClip> createState() => _StageClipState();
}

class _StageClipState extends State<StageClip> {
  VideoPlayerController? _video;
  String? _scene;
  bool _failed = false;
  bool _ended = false;
  bool _loop = false;
  int _generation = 0;

  /// Sichtbar? Unter dem Vollbild (Route darüber) hält der Clip an.
  bool _visible = true;

  bool get _muted => !StageClip._soundOn.contains(_scene);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _visible) {
      _visible = visible;
      final v = _video;
      if (v != null && v.value.isInitialized && !_ended) {
        if (visible) {
          v.setVolume(_muted ? 0 : 1);
          v.play();
        } else {
          v.pause();
        }
      }
    }
    final scope = StageScope.of(context);
    final s = scope.shown;
    if (s.kind != StageKind.video || s.sceneEventId == _scene) {
      if (s.loop != _loop) {
        _loop = s.loop;
        _video?.setLooping(_loop);
      }
      return;
    }
    _scene = s.sceneEventId;
    _loop = s.loop;
    _close();
    _failed = false;
    _ended = false;
    final video = s.pictureEvent;
    // Beim Öffnen mit Bild danach: gleich das Bild.
    if (!scope.isLive && !s.loop && s.after != null) {
      _ended = true;
      return;
    }
    if (video == null) {
      _failed = true;
      return;
    }
    unawaited(_open(video));
  }

  Future<void> _open(Event video) async {
    final generation = ++_generation;
    VideoPlayerController? controller;
    try {
      final opener = StageClip.debugOpener;
      if (opener == null && !PlatformInfos.supportsVideoPlayer) {
        throw UnsupportedError('Kein Videoplayer auf dieser Plattform');
      }
      controller = await (opener ?? openEventVideo)(video);
      if (!mounted || generation != _generation) {
        await controller.dispose();
        return;
      }
      _video = controller;
      await controller.initialize();
      if (!mounted || generation != _generation) return;
      await controller.setVolume(_muted ? 0 : 1);
      await controller.setLooping(_loop);
      controller.addListener(_onTick);
      if (_visible) await controller.play();
      if (mounted) setState(() {});
    } catch (e, s) {
      Logs().w('Präsentation: Clip nicht abspielbar', e, s);
      if (generation != _generation) return;
      if (controller != null && _video == controller) _close();
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Am Ende (ohne `loop`) das Bild danach zeigen, sonst hält der Player
  /// das letzte Bild.
  void _onTick() {
    final v = _video?.value;
    if (v == null || _loop || _ended || !v.isInitialized) return;
    if (v.isCompleted ||
        (v.duration > Duration.zero &&
            v.position >= v.duration &&
            !v.isPlaying)) {
      setState(() => _ended = true);
    }
  }

  void _close() {
    _generation++;
    final v = _video;
    _video = null;
    if (v == null) return;
    v.removeListener(_onTick);
    // Erst anhalten, dann freigeben (macOS spielt sonst weiter).
    v.pause();
    v.dispose();
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  void _toggleSound() {
    final scene = _scene;
    if (scene == null) return;
    setState(() {
      if (!StageClip._soundOn.remove(scene)) {
        StageClip._soundOn
          ..clear()
          ..add(scene);
      }
    });
    _video?.setVolume(_muted ? 0 : 1);
  }

  @override
  Widget build(BuildContext context) {
    final scope = StageScope.of(context);
    final s = scope.shown;
    final after = s.after;
    final afterPicture = after == null
        ? null
        : scope.pictureBuilder(
            context,
            s.mediaEvent(widget.controller.room, after, 'after'),
          );
    final video = _video;
    final playing = video != null && video.value.isInitialized && !_failed;
    final Widget body;
    if ((_ended || _failed) && afterPicture != null) {
      body = KeyedSubtree(key: StageClip.afterKey, child: afterPicture);
    } else if (playing) {
      body = KeyedSubtree(key: StageClip.videoKey, child: _player(video));
    } else {
      body = KeyedSubtree(key: StageClip.posterKey, child: _poster(context, s));
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedSwitcher(
          duration: scope.reduced
              ? Duration.zero
              : const Duration(milliseconds: 600),
          child: body,
        ),
        if (playing && !_ended) _soundButton(context),
      ],
    );
  }

  /// Füllt die Bühne wie ein Bild (`cover`).
  Widget _player(VideoPlayerController video) => ClipRect(
    child: FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: video.value.size.width,
        height: video.value.size.height,
        child: VideoPlayer(video),
      ),
    ),
  );

  /// Vorschaubild des Clips (Thumbnail des `m.video`), oder dunkel.
  Widget _poster(BuildContext context, StageState s) {
    final scope = StageScope.of(context);
    final video = s.pictureEvent;
    if (video == null) {
      return ColoredBox(color: AppColors.of(context).mediaBackground);
    }
    if (!scope.defaultPictures) return scope.pictureBuilder(context, video);
    return MxcImage(
      key: ValueKey('poster-${video.eventId}'),
      event: video,
      isThumbnail: true,
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
    );
  }

  Widget _soundButton(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.of(context);
    return Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 52),
        child: Material(
          color: scheme.inverseSurface.withValues(alpha: 0.85),
          shape: const CircleBorder(),
          child: IconButton(
            key: StageClip.soundKey,
            visualDensity: VisualDensity.compact,
            tooltip: _muted
                ? l10n.presentationSoundOn
                : l10n.presentationSoundOff,
            color: scheme.onInverseSurface,
            icon: Icon(
              _muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
              size: 18,
            ),
            onPressed: _toggleSound,
          ),
        ),
      ),
    );
  }
}
