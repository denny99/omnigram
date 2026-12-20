// Messenger (Präsentation): Rückblick und Abspann auf der Bühne, gebaut
// nach dem Spielerfenster von D&D Studio (players.html, `film`/`credits`).
//
// Rückblick (`slides`): die Folien überblenden 1,5 s, jede driftet mit Ken
// Burns und steht ihre `seconds`; mit `recap` steht am Anfang 5,5 s „Was
// bisher geschah“. Am Ende bleibt die letzte Folie stehen.
//
// Abspann (`credits`): Titel, Helden, Begegnungen, Schauplätze und Zeilen
// rollen mit 36 px/s über dem abgedunkelten Bild von unten herauf, bis die
// Mitte des letzten Teils in der Mitte steht; dort bleibt er.
//
// Beide laufen nur, wenn die Bühne sie live hat kommen sehen; beim Öffnen
// steht gleich das Ende (letzte Folie, Abspann am Ende).
import 'dart:math';

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Rückblick im Platz [StageSlot.scene]. Die Bühne legt die Szene unter
/// einen Key je Szene: jede neue Folienszene bekommt einen frischen State.
class StageSlides extends StatefulWidget {
  final PresentationController controller;

  const StageSlides({required this.controller, super.key});

  /// Überblenden zwischen zwei Folien.
  static const crossfade = Duration(milliseconds: 1500);

  /// So lange steht „Was bisher geschah“ am Anfang.
  static const heading = Duration(milliseconds: 5500);

  static const headingKey = ValueKey('stage-slides-heading');

  /// Key der Folie [index] (Tests).
  static ValueKey<String> slideKey(int index) => ValueKey('stage-slide-$index');

  @override
  State<StageSlides> createState() => _StageSlidesState();
}

class _StageSlidesState extends State<StageSlides>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(vsync: this);
  String? _scene;
  bool _live = false;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = StageScope.of(context);
    _reduced = scope.reduced;
    final s = scope.shown;
    if (s.sceneEventId == _scene) return;
    // Live festhalten, solange es stimmt: der nächste Refold vergisst es.
    _scene = s.sceneEventId;
    _live = scope.isLive;
    _clock.stop();
    if (!_live) {
      _clock.value = 1;
      return;
    }
    final total = _total(s.slides);
    final head = s.recap
        ? StageSlides.heading + const Duration(milliseconds: 1200)
        : Duration.zero;
    _clock.duration = (total > head ? total : head) + StageSlides.crossfade;
    _clock.forward(from: 0);
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  /// Folien, deren Bild schon vorgeladen wird.
  final _preloaded = <int>{};

  /// Lädt die Folie [i] vorab (nur mit den Standard-Bildern), damit sie
  /// nicht leer einblendet.
  void _preload(StageState s, int i, {required bool defaults}) {
    if (!defaults || i >= s.slides.length || !_preloaded.add(i)) return;
    final image = s.slides[i].image;
    if (image == null) return;
    final event = s.mediaEvent(widget.controller.room, image, 'slide$i');
    PresentationStage.defaultPrecache(context, event).catchError(
      (Object e, StackTrace st) =>
          Logs().w('Präsentation: Folie nicht vorgeladen', e, st),
    );
  }

  static Duration _secs(RecapSlide s) =>
      Duration(milliseconds: (max(s.seconds, 0.5) * 1000).round());

  static Duration _total(List<RecapSlide> slides) =>
      slides.fold(Duration.zero, (t, s) => t + _secs(s));

  @override
  Widget build(BuildContext context) {
    final scope = StageScope.of(context);
    final s = scope.shown;
    final slides = s.slides;
    if (slides.isEmpty) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _clock,
      builder: (context, _) {
        final ms = !_live
            ? double.infinity
            : _clock.value * (_clock.duration?.inMilliseconds ?? 0);
        // Beginn jeder Folie (ms).
        final starts = <double>[];
        var at = 0.0;
        for (final slide in slides) {
          starts.add(at);
          at += _secs(slide).inMilliseconds;
        }
        var i = 0;
        while (i + 1 < slides.length && starts[i + 1] <= ms) {
          i++;
        }
        if (_live) _preload(s, i + 1, defaults: scope.defaultPictures);
        final fadeMs = StageSlides.crossfade.inMilliseconds;
        final since = ms - starts[i];
        final fading = _live && !_reduced && i > 0 && since < fadeMs;
        final children = <Widget>[
          if (fading) _slide(context, s, i - 1, ms - starts[i - 1], 1),
          _slide(
            context,
            s,
            i,
            since,
            fading ? (since / fadeMs).clamp(0.0, 1.0) : 1,
          ),
        ];
        final caption = slides[i].title?.trim() ?? '';
        final head = _headingOpacity(s, ms);
        return Stack(
          fit: StackFit.expand,
          children: [
            ...children,
            if (caption.isNotEmpty) _caption(context, caption),
            if (head > 0)
              Opacity(
                key: StageSlides.headingKey,
                opacity: head,
                child: _heading(context),
              ),
          ],
        );
      },
    );
  }

  /// Folie [i], [since] ms nach ihrem Beginn; driftet über ihre Sekunden
  /// plus 3 s, jede zweite andersherum.
  Widget _slide(
    BuildContext context,
    StageState s,
    int i,
    double since,
    double opacity,
  ) {
    final scope = StageScope.of(context);
    final image = s.slides[i].image;
    var child = image == null
        ? const SizedBox.expand() as Widget
        : scope.pictureBuilder(
            context,
            s.mediaEvent(widget.controller.room, image, 'slide$i'),
          );
    if (_live && !_reduced) {
      final span = _secs(s.slides[i]).inMilliseconds + 3000;
      final k = Curves.easeInOut.transform((since / span).clamp(0.0, 1.0));
      final sign = i.isEven ? 1.0 : -1.0;
      child = FractionalTranslation(
        translation: Offset(sign * 0.012 * k, sign * 0.008 * k),
        child: Transform.scale(scale: 1 + 0.08 * k, child: child),
      );
    }
    return Opacity(
      key: StageSlides.slideKey(i),
      opacity: opacity,
      child: child,
    );
  }

  /// Die Überschrift: 0,3 s nach dem Start herein (1,2 s), nach 5,5 s
  /// wieder hinaus.
  double _headingOpacity(StageState s, double ms) {
    if (!s.recap || !_live) return 0;
    const fade = 1200.0;
    final out = StageSlides.heading.inMilliseconds.toDouble();
    if (ms < 300) return 0;
    if (ms < 300 + fade) return (ms - 300) / fade;
    if (ms < out) return 1;
    return (1 - (ms - out) / fade).clamp(0.0, 1.0);
  }

  Widget _heading(BuildContext context) {
    final colors = AppColors.of(context);
    return IgnorePointer(
      child: Align(
        alignment: const Alignment(0, -0.82),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              L10n.of(context).presentationRecap,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                color: colors.onMedia,
                fontWeight: FontWeight.w600,
                shadows: _shadows,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _caption(BuildContext context, String text) {
    final colors = AppColors.of(context);
    return IgnorePointer(
      child: Align(
        alignment: const Alignment(0, 0.62),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            text,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: colors.onMedia,
              fontStyle: FontStyle.italic,
              shadows: _shadows,
            ),
          ),
        ),
      ),
    );
  }
}

final _shadows = [
  Shadow(color: Colors.black.withAlpha(217), blurRadius: 3),
  Shadow(color: Colors.black.withAlpha(153), blurRadius: 12),
];

/// Abspann im Platz [StageSlot.front]. Gibt immer ein Widget (eigener
/// Zustand), ohne `credits` ein leeres.
class StageCredits extends StatefulWidget {
  final PresentationController controller;

  const StageCredits({required this.controller, super.key});

  /// Geschwindigkeit der Rolle.
  static const pixelsPerSecond = 36.0;

  static const rollKey = ValueKey('stage-credits-roll');

  @override
  State<StageCredits> createState() => _StageCreditsState();
}

class _StageCreditsState extends State<StageCredits>
    with SingleTickerProviderStateMixin {
  late final _roll = AnimationController(vsync: this);
  final _contentKey = GlobalKey();
  final _lastKey = GlobalKey();

  /// Stand, mit dem der gezeigte Abspann kam.
  String? _id;
  bool _live = false;

  /// Weg der Rolle (px, von unten bis zum Ende), sobald gemessen.
  ({double from, double to})? _path;
  double _measuredFor = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = StageScope.of(context);
    final s = scope.shown;
    if (s.credits == null) {
      _id = null;
      _path = null;
      _roll.stop();
      return;
    }
    if (s.changeEventId == _id) return;
    _id = s.changeEventId;
    _live = scope.isLive && !scope.reduced;
    _path = null;
    _measuredFor = -1;
    _roll
      ..stop()
      ..value = 0;
  }

  @override
  void dispose() {
    _roll.dispose();
    super.dispose();
  }

  /// Misst nach dem Aufbau, wie weit die Rolle laufen muss, und startet sie
  /// (live) oder stellt sie ans Ende.
  void _measure(double height) {
    if (_measuredFor == height) return;
    _measuredFor = height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final content = _contentKey.currentContext?.findRenderObject();
      final last = _lastKey.currentContext?.findRenderObject();
      if (content is! RenderBox || last is! RenderBox || !content.hasSize) {
        return;
      }
      final lastTop = last.localToGlobal(Offset.zero, ancestor: content).dy;
      final to = min(height / 2 - (lastTop + last.size.height / 2), 0.0);
      final from = height;
      final first = _path == null;
      setState(() => _path = (from: from, to: to));
      if (!first) return;
      if (_live) {
        final secs = max(8.0, (from - to) / StageCredits.pixelsPerSecond);
        _roll.duration = Duration(milliseconds: (secs * 1000).round());
        _roll.forward(from: 0);
      } else {
        _roll.value = 1;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scope = StageScope.of(context);
    final credits = scope.shown.credits;
    if (credits == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: ColoredBox(
        color: Colors.black.withAlpha(160),
        child: ClipRect(
          child: LayoutBuilder(
            builder: (context, box) {
              _measure(box.maxHeight);
              return OverflowBox(
                alignment: Alignment.topCenter,
                minHeight: 0,
                maxHeight: double.infinity,
                child: AnimatedBuilder(
                  animation: _roll,
                  builder: (context, child) {
                    final path = _path;
                    final y = path == null
                        ? box.maxHeight
                        : path.from + (path.to - path.from) * _roll.value;
                    return Opacity(
                      opacity: path == null ? 0 : 1,
                      child: Transform.translate(
                        offset: Offset(0, y),
                        child: child,
                      ),
                    );
                  },
                  child: _content(context, credits, box.maxHeight),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, Credits c, double height) {
    final theme = Theme.of(context);
    final on = AppColors.of(context).onMedia;
    final gap = SizedBox(height: max(height * 0.12, 32));
    final l10n = L10n.of(context);
    TextStyle? style(TextStyle? base, {bool bold = false}) => base?.copyWith(
      color: on,
      fontWeight: bold ? FontWeight.w600 : null,
      shadows: _shadows,
    );
    final sections = <Widget>[];
    void section(String head, List<String> items, TextStyle? itemStyle) {
      if (items.isEmpty) return;
      sections.add(
        Column(
          children: [
            if (head.isNotEmpty) ...[
              Text(
                head,
                textAlign: TextAlign.center,
                style: style(
                  theme.textTheme.headlineSmall,
                  bold: true,
                )?.copyWith(letterSpacing: 1),
              ),
              const SizedBox(height: 16),
            ],
            for (final item in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  item,
                  textAlign: TextAlign.center,
                  style: itemStyle,
                ),
              ),
          ],
        ),
      );
    }

    section(
      l10n.presentationCreditsHeroes,
      c.heroes,
      style(theme.textTheme.titleLarge, bold: true),
    );
    section(
      l10n.presentationCreditsMet,
      c.npcs,
      style(theme.textTheme.titleLarge),
    );
    section(
      l10n.presentationCreditsPlaces,
      c.places,
      style(theme.textTheme.titleMedium)?.copyWith(fontStyle: FontStyle.italic),
    );
    section('', c.lines, style(theme.textTheme.headlineSmall, bold: true));
    final title = c.title?.trim() ?? '';
    if (title.isNotEmpty) {
      sections.insert(
        0,
        Text(
          title,
          textAlign: TextAlign.center,
          style: style(theme.textTheme.displaySmall, bold: true),
        ),
      );
    }
    if (sections.isEmpty) sections.add(const SizedBox.shrink());
    return Padding(
      key: StageCredits.rollKey,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: Column(
          key: _contentKey,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, w) in sections.indexed) ...[
              if (i > 0) gap,
              if (i == sections.length - 1)
                KeyedSubtree(key: _lastKey, child: w)
              else
                w,
            ],
          ],
        ),
      ),
    );
  }
}
