// Messenger (Präsentation): Wetter über dem Bild der Bühne (Spezifikation §2
// `weather`), wie im Spielerfenster von D&D Studio: Regen, Schnee und Asche
// als Teilchen auf einem CustomPainter mit Ticker, Nebel als zwei treibende
// Verläufe. Ein Wechsel blendet das alte Wetter aus (0,8 s), dann das neue
// ein. Bei „Bewegung reduzieren“ ein stilles Bild ohne Ticker.
import 'dart:math';

import 'package:fluffychat/presentation/stage_palette.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';

/// Wetterarten, die die Bühne kennt.
const stageWeatherKinds = {'rain', 'snow', 'ash', 'fog'};

/// Teilchen je 1920 px Breite.
const _perWidth = {'rain': 150, 'snow': 120, 'ash': 90};

class StageWeather extends StatefulWidget {
  /// `rain`, `snow`, `ash`, `fog` oder null.
  final String? kind;

  const StageWeather({required this.kind, super.key});

  static const fadeDuration = Duration(milliseconds: 800);

  @override
  State<StageWeather> createState() => _StageWeatherState();
}

class _StageWeatherState extends State<StageWeather>
    with TickerProviderStateMixin {
  late final _ticker = createTicker(_tick);
  late final _fade = AnimationController(
    vsync: this,
    duration: StageWeather.fadeDuration,
    value: 1,
  );
  final _frame = ValueNotifier<int>(0);
  late WeatherSim _sim = WeatherSim(_valid(widget.kind));
  Duration _last = Duration.zero;
  bool _reduced = false;

  static String? _valid(String? kind) =>
      stageWeatherKinds.contains(kind) ? kind : null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _sync();
  }

  @override
  void didUpdateWidget(StageWeather old) {
    super.didUpdateWidget(old);
    final next = _valid(widget.kind);
    if (next == _valid(old.kind)) return;
    if (_reduced || _sim.kind == null) {
      _swap(next);
      _fade.value = 1;
      return;
    }
    // Erst das alte Wetter ausblenden, dann das neue einblenden.
    _fade.reverse().whenCompleteOrCancel(() {
      if (!mounted || _valid(widget.kind) != next) return;
      _swap(next);
      _fade.forward();
    });
  }

  void _swap(String? kind) {
    setState(() => _sim = WeatherSim(kind));
    _sync();
  }

  void _sync() {
    final run = _sim.kind != null && !_reduced;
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
    _sim.step(dt);
    _frame.value++;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _fade.dispose();
    _frame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_sim.kind == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: FadeTransition(
        opacity: _fade,
        child: CustomPaint(
          painter: WeatherPainter(_sim, _frame),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _Drop {
  double x, y, ph;
  final double z;
  final bool ember;
  _Drop(this.x, this.y, this.z, this.ph, this.ember);
}

/// Die Teilchen eines Wetters; bewegt vom Ticker, gezeichnet vom
/// [WeatherPainter].
class WeatherSim {
  final String? kind;
  final drops = <_Drop>[];
  final Random _rand;
  Size size = Size.zero;
  double time = 0;

  WeatherSim(this.kind) : _rand = stageRandom('weather|$kind');

  _Drop _drop(Size s, {required bool anywhere}) => _Drop(
    _rand.nextDouble() * s.width,
    anywhere ? _rand.nextDouble() * s.height : -10 - _rand.nextDouble() * 40,
    0.4 + _rand.nextDouble() * 0.6,
    _rand.nextDouble() * 6.3,
    kind == 'ash' && _rand.nextDouble() < 0.18,
  );

  void ensure(Size s) {
    final per = _perWidth[kind];
    if (per == null || s.isEmpty) return;
    if (drops.isNotEmpty && s == size) return;
    size = s;
    final n = (per * (s.width / 1920).clamp(0.4, 1.5)).round();
    drops
      ..clear()
      ..addAll([for (var i = 0; i < n; i++) _drop(s, anywhere: true)]);
  }

  void step(double dt) {
    time += dt;
    final w = size.width, h = size.height;
    for (final p in drops) {
      switch (kind) {
        case 'rain':
          p.x -= 260 * p.z * dt;
          p.y += 1300 * p.z * dt;
        case 'snow':
          p.ph += dt;
          p.y += 45 * p.z * dt;
          p.x += sin(p.ph) * 18 * p.z * dt;
        default:
          p.ph += dt * 0.7;
          p.y += 22 * p.z * dt;
          p.x += (sin(p.ph) * 14 + 8) * p.z * dt;
      }
      if (p.y > h + 30 || p.x < -40 || p.x > w + 40) {
        final n = _drop(size, anywhere: false);
        p
          ..x = _rand.nextDouble() * (w + 200) - (kind == 'rain' ? 0 : 100)
          ..y = n.y
          ..ph = n.ph;
      }
    }
  }
}

class WeatherPainter extends CustomPainter {
  final WeatherSim sim;

  WeatherPainter(this.sim, Listenable frame) : super(repaint: frame);

  String? get kind => sim.kind;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (sim.kind == 'fog') {
      _fog(canvas, size);
    } else {
      sim.ensure(size);
      _particles(canvas);
    }
    canvas.restore();
  }

  void _particles(Canvas g) {
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (final p in sim.drops) {
      switch (sim.kind) {
        case 'rain':
          paint
            ..color = StagePalette.rain.withValues(alpha: 0.18 + p.z * 0.3)
            ..strokeWidth = p.z * 1.4;
          g.drawLine(
            Offset(p.x, p.y),
            Offset(p.x + 5 * p.z, p.y - 24 * p.z),
            paint,
          );
        case 'snow':
          paint.color = StagePalette.snow.withValues(alpha: 0.45 + p.z * 0.45);
          g.drawCircle(Offset(p.x, p.y), 1 + p.z * 2.4, paint);
        default:
          if (p.ember) {
            paint.color = Color.lerp(
              StagePalette.ember,
              StagePalette.sparks,
              (sin(p.ph * 3) + 1) / 2,
            )!.withValues(alpha: 0.5 + p.z * 0.4);
          } else {
            paint.color = StagePalette.ash.withValues(alpha: 0.35 + p.z * 0.4);
          }
          final s = p.ember ? 2.2 : 3.0;
          g.drawRect(
            Rect.fromLTWH(p.x, p.y, p.z * s, p.z * (p.ember ? 2.2 : 2)),
            paint,
          );
      }
    }
  }

  /// Zwei Nebelschichten treiben gegeneinander (60 s und 85 s hin und her).
  void _fog(Canvas g, Size size) {
    double drift(double period, bool reverse) {
      final t = (sim.time / period) % 2;
      final k = Curves.easeInOut.transform(t <= 1 ? t : 2 - t);
      return (reverse ? 1 - k : k) * 0.24 - 0.12;
    }

    final w = size.width, h = size.height;
    for (final (shift, alpha, mirror) in [
      (drift(60, false), 1.0, false),
      (drift(85, true), 0.8, true),
    ]) {
      final dx = shift * w;
      void blob(double cx, double cy, double rx, double ry, double a) {
        final x = (mirror ? 1 - cx : cx) * w + dx;
        final rect = Rect.fromCenter(
          center: Offset(x, cy * h),
          width: rx * 2 * w * 2,
          height: ry * 2 * h,
        );
        g.drawOval(
          rect,
          Paint()
            ..shader = RadialGradient(
              colors: [
                StagePalette.fog.withValues(alpha: a * alpha),
                StagePalette.fog.withValues(alpha: 0),
              ],
              stops: const [0, 0.7],
            ).createShader(rect),
        );
      }

      blob(0.25, 0.7, 0.3, 0.22, 0.32);
      blob(0.7, 0.4, 0.34, 0.2, 0.26);
      blob(0.45, 0.2, 0.26, 0.18, 0.2);
      final low = Rect.fromLTWH(0, 0, w, h);
      g.drawRect(
        low,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              StagePalette.fog.withValues(alpha: 0),
              StagePalette.fog.withValues(alpha: 0),
              StagePalette.fog.withValues(alpha: 0.22 * alpha * 0.5),
            ],
            stops: const [0, 0.4, 1],
          ).createShader(low),
      );
    }
  }

  @override
  bool shouldRepaint(WeatherPainter old) => old.sim != sim;
}
