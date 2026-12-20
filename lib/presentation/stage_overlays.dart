// Messenger (Präsentation): Overlays über dem Bild der Bühne (Spezifikation
// §2 `overlay`/`fx`), nachgebaut nach dem Spielerfenster von D&D Studio
// (players.html): Blut und Schlamm aus gemalten Spritzern (assets), Wasser,
// Risse und Frost gezeichnet, je Szene mit festem Zufall. Dazu die
// Bausteine eigener Effekte (`fx`): Tönung, Glühen, Körnung, Flackern,
// Farbsaum, Pulsieren und Teilchen.
import 'dart:math';

import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_palette.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';

/// Overlays, die das Studio kennt; jeder andere Name ist ein eigener Effekt
/// und kommt allein über [StageFx].
const stageOverlayKinds = {'blood', 'mud', 'water', 'cracks', 'frost'};

/// Gemalte Spritzer: Name, Größe (Anteil der Höhe), darf sich drehen.
const _overlayPictures = {
  'blood': [
    ('blood_1', 0.42, true),
    ('blood_2', 0.5, true),
    ('blood_3', 0.38, false),
  ],
  'mud': [('mud_1', 0.34, true), ('mud_2', 0.45, true)],
};

/// Ein Overlay [kind] über der ganzen Bühne; [seed] (die Szene) legt den
/// Zufall fest.
class StageOverlay extends StatelessWidget {
  final String kind;
  final String seed;

  const StageOverlay({required this.kind, required this.seed, super.key});

  @override
  Widget build(BuildContext context) {
    if (!stageOverlayKinds.contains(kind)) return const SizedBox.shrink();
    final pictures = _overlayPictures[kind];
    if (pictures == null) {
      return IgnorePointer(
        child: CustomPaint(
          painter: OverlayPainter(kind, seed),
          size: Size.infinite,
        ),
      );
    }
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, h = box.maxHeight;
          final r = stageRandom('$kind|$seed');
          final mud = kind == 'mud';
          final n = 2 + r.nextInt(2);
          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              for (var i = 0; i < n; i++)
                () {
                  final (name, size, turn) =
                      pictures[r.nextInt(pictures.length)];
                  final s = h * size * (0.75 + r.nextDouble() * 0.5);
                  final a = turn
                      ? r.nextDouble() * 2 * pi
                      : (r.nextDouble() - 0.5) * 0.25;
                  // Blut von Rändern und Ecken, Schlamm von unten.
                  final x =
                      (mud
                          ? r.nextDouble()
                          : r.nextDouble() < 0.5
                          ? r.nextDouble() * 0.3
                          : 0.7 + r.nextDouble() * 0.3) *
                      w;
                  final y =
                      (mud
                          ? 0.65 + r.nextDouble() * 0.4
                          : name == 'blood_3'
                          ? r.nextDouble() * 0.25
                          : r.nextDouble()) *
                      h;
                  return Positioned(
                    left: x - s / 2,
                    top: y - s / 2,
                    width: s,
                    height: s,
                    child: Transform.rotate(
                      angle: a,
                      child: Opacity(
                        opacity: 0.9,
                        child: Image.asset(
                          'assets/presentation/fx/$name.png',
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  );
                }(),
            ],
          );
        },
      ),
    );
  }
}

/// Zeichnet Wasser, Risse oder Frost wie das Studio.
class OverlayPainter extends CustomPainter {
  final String kind;
  final String seed;

  OverlayPainter(this.kind, this.seed);

  @override
  void paint(Canvas canvas, Size size) {
    final r = stageRandom('$kind|$seed');
    final b = Offset.zero & size;
    canvas.save();
    canvas.clipRect(b);
    switch (kind) {
      case 'water':
        _water(canvas, r, b);
      case 'cracks':
        _cracks(canvas, r, b);
      case 'frost':
        _frost(canvas, r, b);
    }
    canvas.restore();
  }

  /// Ein unregelmäßiger Fleck: ein Kreis mit wackelndem Radius.
  static void _blob(
    Canvas g,
    Random r,
    Paint paint,
    double x,
    double y,
    double rad, [
    int n = 14,
    double wob = 0.35,
  ]) {
    final path = Path();
    for (var i = 0; i <= n; i++) {
      final a = i / n * 2 * pi;
      final rr = rad * (1 - wob / 2 + r.nextDouble() * wob);
      final px = x + cos(a) * rr, py = y + sin(a) * rr;
      i == 0 ? path.moveTo(px, py) : path.lineTo(px, py);
    }
    path.close();
    g.drawPath(path, paint);
  }

  void _water(Canvas g, Random r, Rect b) {
    final n = 40 + r.nextInt(40);
    for (var i = 0; i < n; i++) {
      final x = b.left + r.nextDouble() * b.width;
      final y = b.top + r.nextDouble() * b.height;
      final rad = b.height * (0.004 + pow(r.nextDouble(), 3) * 0.03);
      _blob(
        g,
        r,
        Paint()..color = StagePalette.water.withValues(alpha: 0.10),
        x,
        y,
        rad,
        10,
        0.2,
      );
      g.drawArc(
        Rect.fromCircle(center: Offset(x, y), radius: rad),
        0.3,
        2.5,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(1, rad * 0.12)
          ..color = StagePalette.waterRim.withValues(alpha: 0.28),
      );
      g.drawArc(
        Rect.fromCircle(
          center: Offset(x - rad * 0.15, y - rad * 0.15),
          radius: rad * 0.6,
        ),
        3.6,
        1.3,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = max(1, rad * 0.15)
          ..color = StagePalette.light.withValues(alpha: 0.55),
      );
      if (rad > b.height * 0.015 && r.nextDouble() < 0.5) {
        g.drawRect(
          Rect.fromLTWH(
            x - rad * 0.25,
            y,
            rad * 0.5,
            rad * (2 + r.nextDouble() * 5),
          ),
          Paint()..color = StagePalette.water.withValues(alpha: 0.08),
        );
      }
    }
  }

  void _cracks(Canvas g, Random r, Rect b) {
    final cx =
        b.left +
        b.width *
            (r.nextDouble() < 0.5
                ? 0.2 + r.nextDouble() * 0.15
                : 0.65 + r.nextDouble() * 0.15);
    final cy = b.top + b.height * (0.25 + r.nextDouble() * 0.5);
    final n = 9 + r.nextInt(6);
    final reach = max(b.width, b.height) * 0.6;
    final rays = <List<Offset>>[];
    void stroke(List<Offset> pts, double w) {
      final path = Path()..addPolygon(pts, false);
      for (final (color, lw) in [
        (Colors.black.withValues(alpha: 0.45), w + 1.5),
        (StagePalette.crack.withValues(alpha: 0.8), w),
      ]) {
        g.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = lw
            ..color = color,
        );
      }
    }

    for (var i = 0; i < n; i++) {
      var a = i / n * 2 * pi + r.nextDouble() * 0.4;
      var d = 0.0;
      final pts = [Offset(cx, cy)];
      final limit = reach * (0.4 + r.nextDouble() * 0.6);
      while (d < limit) {
        d += reach * (0.04 + r.nextDouble() * 0.07);
        a += (r.nextDouble() - 0.5) * 0.35;
        pts.add(Offset(cx + cos(a) * d, cy + sin(a) * d));
      }
      rays.add(pts);
      stroke(pts, 1.4);
    }
    for (var ring = 1; ring <= 3; ring++) {
      for (var i = 0; i < n; i++) {
        final pa = rays[i], pb = rays[(i + 1) % n];
        final k = min(min(pa.length, pb.length), ring * 2);
        if (k > 1 && r.nextDouble() < 0.75) {
          final mid = Offset(
            (pa[k - 1].dx + pb[k - 1].dx) / 2 + (r.nextDouble() - 0.5) * 12,
            (pa[k - 1].dy + pb[k - 1].dy) / 2 + (r.nextDouble() - 0.5) * 12,
          );
          stroke([pa[k - 1], mid, pb[k - 1]], 1);
        }
      }
    }
    _blob(
      g,
      r,
      Paint()..color = StagePalette.light.withValues(alpha: 0.25),
      cx,
      cy,
      min(b.width, b.height) * 0.02,
      10,
      0.5,
    );
  }

  void _frost(Canvas g, Random r, Rect b) {
    final m = min(b.width, b.height) * 0.16;
    final on = StagePalette.frost.withValues(alpha: 0.45);
    final off = StagePalette.frost.withValues(alpha: 0);
    for (final (rect, begin, end) in [
      (
        Rect.fromLTWH(b.left, b.top, m, b.height),
        Alignment.centerLeft,
        Alignment.centerRight,
      ),
      (
        Rect.fromLTWH(b.right - m, b.top, m, b.height),
        Alignment.centerRight,
        Alignment.centerLeft,
      ),
      (
        Rect.fromLTWH(b.left, b.top, b.width, m),
        Alignment.topCenter,
        Alignment.bottomCenter,
      ),
      (
        Rect.fromLTWH(b.left, b.bottom - m, b.width, m),
        Alignment.bottomCenter,
        Alignment.topCenter,
      ),
    ]) {
      g.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: begin,
            end: end,
            colors: [on, off],
          ).createShader(rect),
      );
    }
    // Eisfarne wachsen von den Rändern herein.
    final fern = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = StagePalette.fern.withValues(alpha: 0.4);
    void grow(double x, double y, double a, double len, int depth) {
      if (depth > 3 || len < 3) return;
      final x2 = x + cos(a) * len, y2 = y + sin(a) * len;
      fern.strokeWidth = max(0.6, 2.2 - depth * 0.5);
      g.drawLine(Offset(x, y), Offset(x2, y2), fern);
      for (var i = 1; i <= 3; i++) {
        final t = i / 4, px = x + (x2 - x) * t, py = y + (y2 - y) * t;
        grow(px, py, a + 0.7, len * 0.4, depth + 1);
        grow(px, py, a - 0.7, len * 0.4, depth + 1);
      }
    }

    final n = 26 + r.nextInt(14);
    for (var i = 0; i < n; i++) {
      final side = r.nextInt(4), t = r.nextDouble();
      final (x, y, a) = switch (side) {
        0 => (b.left, b.top + t * b.height, 0.0),
        1 => (b.right, b.top + t * b.height, pi),
        2 => (b.left + t * b.width, b.top, pi / 2),
        _ => (b.left + t * b.width, b.bottom, -pi / 2),
      };
      grow(
        x,
        y,
        a + (r.nextDouble() - 0.5) * 0.9,
        m * (0.25 + r.nextDouble() * 0.45),
        0,
      );
    }
  }

  @override
  bool shouldRepaint(OverlayPainter old) =>
      old.kind != kind || old.seed != seed;
}

/// Die Bausteine eines eigenen Effekts (`fx`). Bewegt (Körnung, Flackern,
/// Teilchen, Pulsieren) nur ohne „Bewegung reduzieren“; sonst ein stilles
/// Bild.
class StageFx extends StatefulWidget {
  final OverlayFx fx;

  const StageFx({required this.fx, super.key});

  @override
  State<StageFx> createState() => _StageFxState();
}

class _StageFxState extends State<StageFx> with SingleTickerProviderStateMixin {
  late final _ticker = createTicker(_tick);
  final _frame = ValueNotifier<int>(0);
  final _sim = FxSim();
  Duration _last = Duration.zero;
  bool _reduced = false;

  bool get _moves {
    final fx = widget.fx;
    return fx.grain > 0 ||
        fx.flicker > 0 ||
        fx.pulse > 0 ||
        fx.particles != null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _sync();
  }

  @override
  void didUpdateWidget(StageFx old) {
    super.didUpdateWidget(old);
    // OverlayFx kennt kein ==; nur bei anderen Teilchen neu streuen.
    if (old.fx.particles != widget.fx.particles) _sim.motes.clear();
    _sync();
  }

  void _sync() {
    final run = _moves && !_reduced;
    if (run && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final dt = min(0.05, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    _sim.step(dt, elapsed, widget.fx);
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: CustomPaint(
      painter: FxPainter(widget.fx, _sim, _frame),
      size: Size.infinite,
    ),
  );
}

/// Zustand der bewegten Teile eines Effekts.
class FxSim {
  final motes = <_Mote>[];
  final _rand = Random(7);
  Size size = Size.zero;
  double grainSeed = 0;
  double flicker = 0;
  double time = 0;
  int _lastGrain = 0;

  void ensure(Size s, OverlayFx fx) {
    if (fx.particles == null) return;
    if (motes.isNotEmpty && s == size) return;
    size = s;
    final n =
        ((fx.particles == 'sparks' ? 40 : 70) *
                (s.width / 1920).clamp(0.4, 1.5))
            .round();
    motes
      ..clear()
      ..addAll([
        for (var i = 0; i < n; i++)
          _Mote(
            _rand.nextDouble() * s.width,
            _rand.nextDouble() * s.height,
            0.4 + _rand.nextDouble() * 0.6,
            _rand.nextDouble() * 6.3,
          ),
      ]);
  }

  void step(double dt, Duration elapsed, OverlayFx fx) {
    time += dt;
    // Körnung etwa zwölfmal je Sekunde neu.
    if (elapsed.inMilliseconds - _lastGrain > 80) {
      grainSeed = _rand.nextDouble();
      _lastGrain = elapsed.inMilliseconds;
    }
    if (fx.flicker > 0) {
      flicker = _rand.nextDouble() < 0.08
          ? fx.flicker * (0.15 + _rand.nextDouble() * 0.25)
          : fx.flicker * _rand.nextDouble() * 0.05;
    }
    final w = size.width, h = size.height;
    for (final p in motes) {
      p.ph += dt;
      switch (fx.particles) {
        case 'sparks':
          p.y -= 160 * p.z * dt;
          p.x += sin(p.ph * 9) * 30 * dt;
        case 'dust':
          p.y += 12 * p.z * dt;
          p.x += (sin(p.ph) * 10 + 6) * p.z * dt;
        default:
          p.y -= 22 * p.z * dt;
          p.x += sin(p.ph * 0.8) * 12 * p.z * dt;
      }
      if (p.y < -10 || p.y > h + 10 || p.x < -10 || p.x > w + 10) {
        p.x = _rand.nextDouble() * w;
        p.y = fx.particles == 'dust' ? -5 : h + 5;
      }
    }
  }
}

class _Mote {
  double x, y, ph;
  final double z;
  _Mote(this.x, this.y, this.z, this.ph);
}

class FxPainter extends CustomPainter {
  final OverlayFx fx;
  final FxSim sim;

  FxPainter(this.fx, this.sim, Listenable frame) : super(repaint: frame);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final tint = StagePalette.parseHex(fx.tint);
    canvas.save();
    canvas.clipRect(rect);
    // Tönung: Farbton des Bildes zur Farbe hin, Deckkraft 0,28.
    if (tint != null) {
      canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.color
          ..color = tint.withValues(alpha: 0.28),
      );
    }
    // Glühen von den Rändern, auf Wunsch atmend (3,2 s).
    if (fx.glow > 0) {
      var a = fx.glow * 0.9;
      if (fx.pulse > 0) {
        final k = (1 - cos(sim.time / 3.2 * 2 * pi)) / 2;
        a *= 1 - 0.65 * k;
      }
      canvas.drawRect(
        rect,
        Paint()
          ..blendMode = BlendMode.screen
          ..shader = RadialGradient(
            radius: 0.75,
            colors: [
              Colors.transparent,
              Colors.transparent,
              (tint ?? StagePalette.light).withValues(alpha: a),
            ],
            stops: const [0, 0.4, 1.05],
          ).createShader(rect),
      );
    }
    // Pulsieren ohne Glühen: der Rand atmet in der Tönung.
    if (fx.pulse > 0 && fx.glow == 0) {
      final k = (1 - cos(sim.time / 3.2 * 2 * pi)) / 2;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            radius: 0.8,
            colors: [
              Colors.transparent,
              (tint ?? StagePalette.light).withValues(
                alpha: fx.pulse * 0.35 * (0.4 + 0.6 * k),
              ),
            ],
            stops: const [0.55, 1],
          ).createShader(rect),
      );
    }
    // Farbsaum: rot links, türkis rechts (billige Näherung an das
    // verschobene Farbbild des Studios).
    if (fx.aberration > 0) {
      final a = fx.aberration * 0.22;
      for (final (color, begin) in [
        (StagePalette.abRed, Alignment.centerLeft),
        (StagePalette.abCyan, Alignment.centerRight),
      ]) {
        canvas.drawRect(
          rect,
          Paint()
            ..blendMode = BlendMode.screen
            ..shader = LinearGradient(
              begin: begin,
              end: Alignment.center,
              colors: [
                color.withValues(alpha: a),
                Colors.transparent,
              ],
              stops: const [0, 0.35],
            ).createShader(rect),
        );
      }
    }
    // Körnung: feines Rauschen, überlagert.
    if (fx.grain > 0) {
      final r = Random((sim.grainSeed * 1e6).round());
      final light = Paint()
        ..color = StagePalette.light.withValues(alpha: fx.grain * 0.35);
      final dark = Paint()
        ..color = Colors.black.withValues(alpha: fx.grain * 0.35);
      final n = (size.width * size.height / 900).clamp(200, 4000).round();
      for (var i = 0; i < n; i++) {
        canvas.drawRect(
          Rect.fromLTWH(
            r.nextDouble() * size.width,
            r.nextDouble() * size.height,
            1.5,
            1.5,
          ),
          r.nextBool() ? light : dark,
        );
      }
    }
    // Flackern: das Licht geht kurz zurück.
    if (fx.flicker > 0 && sim.flicker > 0) {
      canvas.drawRect(
        rect,
        Paint()..color = Colors.black.withValues(alpha: sim.flicker),
      );
    }
    // Teilchen: Lichter, Funken oder Staub.
    final particles = fx.particles;
    if (particles != null) {
      sim.ensure(size, fx);
      final base = switch (particles) {
        'sparks' => StagePalette.sparks,
        'dust' => StagePalette.dust,
        _ => tint ?? StagePalette.motes,
      };
      for (final p in sim.motes) {
        final s = sin(p.ph * 2.3);
        final a = ((0.35 + 0.4 * s * s) * p.z).clamp(0.0, 1.0);
        if (particles == 'glow') {
          final rad = (1.2 + p.z * 2.2) * 3;
          canvas.drawCircle(
            Offset(p.x, p.y),
            rad,
            Paint()
              ..shader =
                  RadialGradient(
                    colors: [
                      base.withValues(alpha: a),
                      base.withValues(alpha: 0),
                    ],
                  ).createShader(
                    Rect.fromCircle(center: Offset(p.x, p.y), radius: rad),
                  ),
          );
        } else {
          final rad = 0.8 + p.z * 1.4;
          canvas.drawRect(
            Rect.fromLTWH(p.x, p.y, rad, rad),
            Paint()..color = base.withValues(alpha: a),
          );
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(FxPainter old) => true;
}
