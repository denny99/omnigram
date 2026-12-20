// Messenger (Präsentation): 2.5D-Parallaxe eines Bühnenbilds mit
// Tiefenkarte, Port von D&D Studio `app/players_motion.js` (`depth`).
//
// Das Bild steht sofort mit seinem Ken Burns (gleiche Bahn wie `_drift` der
// Bühne); sobald Shader, Bild und Tiefenkarte da sind, zeichnet der Shader
// `shaders/stage_parallax.frag` dasselbe Ken Burns weiter, dazu ein langsames
// Schwanken der Kamera (zwei Sinus mit 13 s und 17 s), das nahe Teile gegen
// ferne verschiebt; Schwanken und ein wenig Extra-Zoom blenden über 3 s ein.
// Kein Gyroskop. Ohne Shader (etwa in Tests) oder bei einem Fehler bleibt
// das Bild mit Ken Burns stehen.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Ken Burns und Schwanken zu einem Zeitpunkt: Zoom um die Mitte, Versatz
/// als Anteil der Box, Parallaxe-Versatz als Anteil des Bilds.
typedef ParallaxView = ({double zoom, Offset pan, Offset off});

/// Die Rechnung der Parallaxe (rein, getestet).
abstract final class ParallaxMath {
  static const kbMs = 40000.0;
  static const kbZoom = 0.06;
  static const kbPan = Offset(0.01, 0.006);
  static const sway = 0.009;
  static const focus = 0.35;
  static const extra = 0.02;
  static const rampMs = 3000.0;

  /// Ken-Burns-Anteil 0..1: 40 s hin, 40 s zurück, ease-in-out (wie
  /// `repeat(reverse: true)` der Bühne).
  static double kenBurns(double ms) {
    final c = ms / kbMs;
    final k = c.floor();
    final f = c - k;
    return Curves.easeInOut.transform(k.isOdd ? 1 - f : f);
  }

  /// Ken Burns [sinceStartMs] nach dem Start der Szene, Schwanken
  /// [sinceReadyMs] nach dem Start des Shaders (null = noch nicht).
  static ParallaxView view({
    required double sinceStartMs,
    double? sinceReadyMs,
    required bool flip,
  }) {
    final e = kenBurns(sinceStartMs);
    final dir = flip ? 1.0 : -1.0;
    final ready = math.max(0.0, sinceReadyMs ?? 0);
    final r = sinceReadyMs == null ? 0.0 : math.min(1.0, ready / rampMs);
    final rr = r * r * (3 - 2 * r);
    final t = ready / 1000;
    return (
      zoom: (1 + kbZoom * e) * (1 + extra * rr),
      pan: Offset(dir * kbPan.dx * e, dir * kbPan.dy * e),
      off: Offset(
        sway * rr * math.sin(t * 2 * math.pi / 13),
        0.55 * sway * rr * math.sin(t * 2 * math.pi / 17 + 1),
      ),
    );
  }

  /// Box-uv → Bild-uv (Skalierung x, y, Versatz x, y) für ein Bild der
  /// Größe [image] mit `BoxFit.cover` in [box], skaliert um [zoom] um die
  /// Mitte und versetzt um [pan] (Anteil der Box), wie `_drift`.
  static (double, double, double, double) transform(
    Size box,
    Size image,
    double zoom,
    Offset pan,
  ) {
    final w = box.width, h = box.height;
    final f = math.max(w / image.width, h / image.height);
    final rw = image.width * f, rh = image.height * f;
    final rx = (w - rw) / 2, ry = (h - rh) / 2;
    return (
      w / (zoom * rw),
      h / (zoom * rh),
      ((0.5 - (0.5 + pan.dx) / zoom) * w - rx) / rw,
      ((0.5 - (0.5 + pan.dy) / zoom) * h - ry) / rh,
    );
  }
}

/// Die Parallaxe einer Bildszene mit Tiefenkarte (Platz [StageSlot.scene]).
class StageParallax extends StatefulWidget {
  final PresentationController controller;

  const StageParallax({required this.controller, super.key});

  static const layerKey = ValueKey('stage-parallax-layer');

  /// Liegt um die Zeichnung des Shaders (Tests).
  static const shaderKey = ValueKey('stage-parallax-shader');

  static const asset = 'shaders/stage_parallax.frag';

  /// Zeichnet die Parallaxe diese Szene (statt Bild mit Ken Burns der
  /// Bühne)?
  static bool wants(StageState s, {required bool reduced}) =>
      s.kind == StageKind.picture &&
      s.pictureEvent != null &&
      s.depth != null &&
      !s.still &&
      !reduced;

  /// Tests: lädt den Shader (etwa einer, der fehlschlägt).
  @visibleForTesting
  static Future<ui.FragmentProgram> Function()? debugProgramLoader;

  /// Tests: liefert die Bytes von Bild und Tiefenkarte.
  @visibleForTesting
  static Future<(Uint8List, Uint8List)> Function(StageState s)?
  debugBytesLoader;

  static Future<ui.FragmentProgram>? _program;

  static Future<ui.FragmentProgram> _loadProgram() =>
      debugProgramLoader?.call() ??
      (_program ??= ui.FragmentProgram.fromAsset(asset));

  @override
  State<StageParallax> createState() => _StageParallaxState();
}

class _StageParallaxState extends State<StageParallax>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _clock = ValueNotifier(Duration.zero);

  StageState? _scene;
  bool _flip = false;
  Size _box = Size.zero;

  ui.FragmentShader? _shader;
  ui.Image? _picture;
  ui.Image? _depth;
  Duration _readyAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    // Der Ken Burns beginnt mit der Szene.
    _ticker = createTicker((elapsed) => _clock.value = elapsed)..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scene != null) return;
    final scope = StageScope.of(context);
    _scene = scope.shown;
    _flip = scope.kenBurnsFlip;
    // Nach dem ersten Layout, damit die Größe der Box bekannt ist.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<(Uint8List, Uint8List)> _bytes(StageState s) async {
    final event = s.pictureEvent!;
    final picture =
        MxcImage.cachedData(
          PresentationStage.pictureCacheName,
          event.eventId,
        ) ??
        (await event.downloadAndDecryptAttachment()).bytes;
    final depth = await s.depthBytes(widget.controller.room);
    if (depth == null) throw StateError('keine Tiefenkarte');
    return (picture, depth);
  }

  /// Dekodiert [bytes]; mit [fit] höchstens so groß wie nötig (ohne
  /// Mipmaps flimmert ein viel größeres Bild beim Bewegen).
  static Future<ui.Image> _decode(Uint8List bytes, [Size? fit]) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    buffer.dispose();
    int? tw, th;
    if (fit != null && fit.width > 0 && fit.height > 0) {
      final k = math.min(
        1.0,
        math.max(fit.width / descriptor.width, fit.height / descriptor.height),
      );
      if (k < 0.95) {
        tw = math.max(1, (descriptor.width * k).round());
        th = math.max(1, (descriptor.height * k).round());
      }
    }
    final codec = await descriptor.instantiateCodec(
      targetWidth: tw,
      targetHeight: th,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    return frame.image;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final scene = _scene!;
    final dpr = math.min(1.5, MediaQuery.devicePixelRatioOf(context));
    ui.Image? picture, depth;
    try {
      final program = await StageParallax._loadProgram();
      final (pictureBytes, depthBytes) =
          await (StageParallax.debugBytesLoader ?? _bytes)(scene);
      if (!mounted) return;
      picture = await _decode(pictureBytes, _box * dpr * 1.15);
      depth = await _decode(depthBytes);
      if (!mounted) {
        picture.dispose();
        depth.dispose();
        return;
      }
      setState(() {
        _shader = program.fragmentShader();
        _picture = picture;
        _depth = depth;
        _readyAt = _clock.value;
      });
    } catch (e, s) {
      picture?.dispose();
      depth?.dispose();
      Logs().w('Präsentation: keine Parallaxe, Bild bleibt flach', e, s);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    _shader?.dispose();
    _picture?.dispose();
    _depth?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scene = _scene!;
    final shader = _shader, picture = _picture, depth = _depth;
    return LayoutBuilder(
      builder: (context, box) {
        _box = box.biggest;
        if (shader != null && picture != null && depth != null) {
          return CustomPaint(
            key: StageParallax.shaderKey,
            size: Size.infinite,
            painter: _ParallaxPainter(
              shader: shader,
              picture: picture,
              depth: depth,
              clock: _clock,
              readyAt: _readyAt,
              flip: _flip,
            ),
          );
        }
        // Solange geladen wird (oder ohne Shader): das Bild mit Ken Burns.
        return AnimatedBuilder(
          animation: _clock,
          child: StageScope.of(
            context,
          ).pictureBuilder(context, scene.pictureEvent!),
          builder: (context, child) {
            final v = ParallaxMath.view(
              sinceStartMs: _clock.value.inMicroseconds / 1000,
              flip: _flip,
            );
            return FractionalTranslation(
              translation: v.pan,
              child: Transform.scale(scale: v.zoom, child: child),
            );
          },
        );
      },
    );
  }
}

class _ParallaxPainter extends CustomPainter {
  final ui.FragmentShader shader;
  final ui.Image picture;
  final ui.Image depth;
  final ValueNotifier<Duration> clock;
  final Duration readyAt;
  final bool flip;

  _ParallaxPainter({
    required this.shader,
    required this.picture,
    required this.depth,
    required this.clock,
    required this.readyAt,
    required this.flip,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final now = clock.value;
    final v = ParallaxMath.view(
      sinceStartMs: now.inMicroseconds / 1000,
      sinceReadyMs: (now - readyAt).inMicroseconds / 1000,
      flip: flip,
    );
    final (sx, sy, ox, oy) = ParallaxMath.transform(
      size,
      Size(picture.width.toDouble(), picture.height.toDouble()),
      v.zoom,
      v.pan,
    );
    // Reihenfolge wie im Shader: uSize, uXf, uOff, uFocus; Sampler.
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, sx)
      ..setFloat(3, sy)
      ..setFloat(4, ox)
      ..setFloat(5, oy)
      ..setFloat(6, v.off.dx)
      ..setFloat(7, v.off.dy)
      ..setFloat(8, ParallaxMath.focus)
      // Linear gefiltert (wie im Studio), sonst springt die Verschiebung
      // an jedem Texel der Tiefenkarte.
      ..setImageSampler(0, picture, filterQuality: FilterQuality.low)
      ..setImageSampler(1, depth, filterQuality: FilterQuality.low);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_ParallaxPainter old) =>
      old.shader != shader ||
      old.picture != picture ||
      old.depth != depth ||
      old.readyAt != readyAt ||
      old.flip != flip;
}
