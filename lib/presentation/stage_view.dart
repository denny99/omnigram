// Messenger (Präsentation): die Bühne eines Präsentationsraums, gebaut nach
// dem Spielerfenster von D&D Studio (players.html). Sie zeigt das stehende
// Bild mit Ken Burns, Übergänge zwischen Szenen, Titel oder Textszene,
// Overlays und Effekte, Wetter, die rote Vignette bei wenig Leben, den
// Hinweis „Spielleitung schreibt …“ und die Pause.
//
// Aufbau: ein Stack mit festen Schichten (hinten nach vorn) und benannten
// Plätzen ([StageSlot]) für weitere Schichten (Würfel, Karte, Clip,
// Rückblick, Abspann, Status, Spotlight).
import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/stage_layers.dart';
import 'package:fluffychat/presentation/stage_overlays.dart';
import 'package:fluffychat/presentation/stage_palette.dart';
import 'package:fluffychat/presentation/stage_parallax.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_weather.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Zeichnet das stehende Bild einer Szene.
typedef StagePictureBuilder =
    Widget Function(BuildContext context, Event picture);

/// Lädt das Bild einer neuen Szene, bevor der Übergang beginnt.
typedef StagePicturePrecache =
    Future<void> Function(BuildContext context, Event picture);

/// Eine weitere Schicht der Bühne; null = an dieser Stelle nichts. Jede
/// Schicht braucht einen festen Key, damit sie und ihre Nachbarn nicht neu
/// aufgebaut werden, wenn andere Schichten kommen oder gehen.
typedef StageLayerBuilder =
    Widget? Function(BuildContext context, PresentationController controller);

/// Plätze für weitere Schichten, von hinten nach vorn.
enum StageSlot {
  /// Ersetzt das Bild der Szene (Clip, Rückblick, große Karte): der erste
  /// Builder, der nicht null gibt, gewinnt. Liegt im Übergang und driftet
  /// mit Ken Burns.
  scene,

  /// Über Bild, Overlay und Effekt, unter dem Wetter; driftet mit
  /// (Tiefen-Parallaxe).
  drifting,

  /// Über dem Wetter, unter Titel und Vignette (Karte, Fundstück).
  overWeather,

  /// Über Titel und Vignette (Status-Chips, Spotlight, Würfel).
  hud,

  /// Ganz vorn, nur unter dem Blitz (Abspann, „Was bisher geschah“).
  front,
}

class PresentationStage extends StatefulWidget {
  final PresentationController controller;

  /// Wie das Bild gezeichnet wird; Standard: [MxcImage] in voller Größe.
  final StagePictureBuilder pictureBuilder;

  /// Lädt ein live gekommenes Bild, bevor sein Übergang beginnt (höchstens
  /// [precacheCap] lang). null = [defaultPrecache], wenn [pictureBuilder]
  /// der Standard ist, sonst ohne Vorladen (Tests mit eigenem Bild).
  final StagePicturePrecache? precache;

  /// Weitere Schichten je Platz.
  final Map<StageSlot, List<StageLayerBuilder>> layers;

  /// Den Szenentitel unten zeigen (im Vollbild aus, solange Untertitel
  /// laufen).
  final bool showTitle;

  /// Platz unten, den etwas über der Bühne verdeckt (im Vollbild die
  /// Eingabe): Die Bildunterschrift steht darüber.
  final double captionInset;

  const PresentationStage({
    required this.controller,
    this.pictureBuilder = defaultPicture,
    this.precache,
    this.layers = const {},
    this.showTitle = true,
    this.captionInset = 0,
    super.key,
  });

  /// Ken Burns: 40 s hin und her, Maßstab 1 → 1,06, Versatz 1 % / 0,6 %.
  static const kenBurnsDuration = Duration(seconds: 40);

  /// Liegt um die Szene, solange Ken Burns läuft (für Tests).
  static const kenBurnsKey = ValueKey('stage-ken-burns');
  static const vignetteKey = ValueKey('stage-vignette');
  static const typingKey = ValueKey('stage-typing');
  static const pauseKey = ValueKey('stage-pause');
  static const titleCardKey = ValueKey('stage-title-card');

  static Widget defaultPicture(BuildContext context, Event picture) => MxcImage(
    key: ValueKey(picture.eventId),
    event: picture,
    // Über den Cache findet das Bild die Bytes, die [defaultPrecache] schon
    // geladen hat, und steht im ersten Frame.
    cacheKey: picture.eventId,
    cacheName: pictureCacheName,
    isThumbnail: false,
    fit: BoxFit.cover,
    width: double.infinity,
    height: double.infinity,
  );

  /// Cache der Bühnenbilder in [MxcImage].
  static const pictureCacheName = 'presentation-stage';

  /// Wie lange ein Übergang höchstens auf sein Bild wartet.
  static const precacheCap = Duration(seconds: 4);

  /// Lädt [picture] herunter, legt die Bytes in den Cache von [MxcImage]
  /// (die letzten vier Bilder bleiben) und dekodiert sie vorab.
  static Future<void> defaultPrecache(
    BuildContext context,
    Event picture,
  ) async {
    final file = await picture.downloadAndDecryptAttachment();
    MxcImage.putCache(pictureCacheName, picture.eventId, file.bytes, keep: 4);
    if (!context.mounted) return;
    await precacheImage(MemoryImage(file.bytes), context);
  }

  @override
  State<PresentationStage> createState() => _PresentationStageState();
}

class _PresentationStageState extends State<PresentationStage>
    with TickerProviderStateMixin {
  late final _kb = AnimationController(
    vsync: this,
    duration: PresentationStage.kenBurnsDuration,
  );
  late final _tx = AnimationController(vsync: this);
  late final _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 550),
  );
  late final _flash = AnimationController(vsync: this);

  /// Jedes neue Bild driftet andersherum als das vorige.
  bool _kbFlip = false;

  /// Die Szene, die gerade ausgeblendet wird, mit ihrem eingefrorenen
  /// Ken-Burns-Stand.
  StageState? _old;
  ({double t, bool flip})? _oldKb;
  String _txKind = 'fade';

  /// Zählt Übergänge: ein abgebrochener räumt die alte Szene des neuen
  /// nicht weg.
  int _txGeneration = 0;
  bool _softFlash = false;

  late StageState _shown = widget.controller.stage;
  bool _reduced = false;

  /// [StageState.changeEventId] des Stands, den diese Bühne live hat kommen
  /// sehen (für [StageScope.liveChangeId]).
  String? _liveChangeId;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    _syncKb();
  }

  @override
  void didUpdateWidget(PresentationStage old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
      _shown = widget.controller.stage;
      _old = null;
      _liveChangeId = null;
      _preloadGeneration++;
      _preloadingScene = null;
      _syncKb();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _kb.dispose();
    _tx.dispose();
    _shake.dispose();
    _flash.dispose();
    super.dispose();
  }

  PresentationController get _c => widget.controller;

  /// Neuer Stand vom Controller. Übergang und Effekt nur, wenn diese Bühne
  /// die Änderung selbst live sieht (nie beim ersten Aufbau, etwa beim
  /// Öffnen des Vollbilds).
  void _onChange() {
    final s = _c.stage;
    if (s.changeEventId != _shown.changeEventId) {
      final live = _c.animateStage;
      if (!_preload(s, live)) _apply(s, live);
    }
    if (mounted) setState(() {});
  }

  /// Szene, deren Bild gerade vorlädt, und die Zählung dazu: ein neuerer
  /// Wechsel macht ein laufendes Vorladen ungültig.
  String? _preloadingScene;
  int _preloadGeneration = 0;

  StagePicturePrecache? get _precache =>
      widget.precache ??
      (identical(widget.pictureBuilder, PresentationStage.defaultPicture)
          ? PresentationStage.defaultPrecache
          : null);

  /// Kommt live eine neue Szene mit Bild, lädt das Bild erst (höchstens
  /// [PresentationStage.precacheCap]); bis dahin bleibt die alte Szene
  /// stehen. Danach läuft der Übergang mit dem dann aktuellen Stand.
  /// true = der Wechsel wartet aufs Bild.
  bool _preload(StageState s, bool live) {
    // Spätere Meldungen zur selben Szene (der Controller setzt
    // animateStage dann wieder auf false) warten mit.
    if (s.sceneEventId == _preloadingScene) return true;
    if (!live || !s.sceneChanged || _reduced) return false;
    if (s.sceneEventId == _shown.sceneEventId) return false;
    final picture = _firstPictureOf(s);
    final precache = _precache;
    if (picture == null || precache == null) return false;
    _preloadingScene = s.sceneEventId;
    final generation = ++_preloadGeneration;
    precache(context, picture)
        .timeout(PresentationStage.precacheCap)
        .catchError(
          (Object e, StackTrace st) =>
              Logs().w('Präsentation: Bild nicht vorgeladen', e, st),
        )
        .whenComplete(() {
          if (!mounted || generation != _preloadGeneration) return;
          _apply(_c.stage, live);
          setState(() {});
        });
    return true;
  }

  /// Zeigt den Stand [s]: Übergang zur neuen Szene, Effekt.
  void _apply(StageState s, bool live) {
    _preloadGeneration++;
    _preloadingScene = null;
    if (s.changeEventId == _shown.changeEventId) return;
    _liveChangeId = live ? s.changeEventId : null;
    if (s.sceneEventId != _shown.sceneEventId) {
      if (live && s.sceneChanged && !_reduced) {
        _startTransition(s);
      } else {
        _txGeneration++;
        _old = null;
        _tx.value = 1;
      }
      _kbFlip = !_kbFlip;
      _kb.value = 0;
    }
    if (live && s.effect != null) _fire(s.effect!);
    _shown = s;
    _syncKb();
  }

  void _startTransition(StageState next) {
    var kind = next.transition;
    if (kind == 'title' && (next.title ?? '').trim().isEmpty) kind = 'black';
    if (!const {'fade', 'black', 'title'}.contains(kind)) kind = 'fade';
    _txKind = kind;
    _old = _shown;
    _oldKb = (t: _kb.value, flip: _kbFlip);
    _tx.duration = Duration(milliseconds: _txTotal[kind]!);
    final generation = ++_txGeneration;
    _tx.forward(from: 0).whenCompleteOrCancel(() {
      if (mounted && generation == _txGeneration) {
        setState(() => _old = null);
      }
    });
  }

  /// Gesamtdauer je Übergang (ms): fade 0,6 s; black 0,75 s Schwarz + 0,4 s
  /// ein; title 0,4 s aus + 0,3 s Karte ein + 2,5 s + 0,8 s aus + 0,6 s ein.
  static const _txTotal = {'fade': 600, 'black': 1150, 'title': 4600};

  /// Deckkraft (alte Szene, neue Szene, Titelkarte) im Übergang.
  (double, double, double) _txOpacity() {
    if (_old == null) return (0, 1, 0);
    double clamp(double v) => v.clamp(0.0, 1.0);
    final ms = _tx.value * _txTotal[_txKind]!;
    switch (_txKind) {
      case 'black':
        return (1 - clamp(ms / 750), clamp((ms - 750) / 400), 0);
      case 'title':
        final card = ms < 400
            ? 0.0
            : ms < 700
            ? (ms - 400) / 300
            : ms < 3200
            ? 1.0
            : 1 - clamp((ms - 3200) / 800);
        return (1 - clamp(ms / 400), clamp((ms - 4000) / 600), card);
      default:
        return (1 - _tx.value, _tx.value, 0);
    }
  }

  void _fire(String effect) {
    switch (effect) {
      case 'shake':
        if (!_reduced) _shake.forward(from: 0);
      case 'flash':
        _softFlash = _reduced;
        _flash.duration = Duration(milliseconds: _reduced ? 1200 : 700);
        _flash.forward(from: 0);
    }
  }

  // Ein Clip spielt, wie er ist (ohne Drift); die Parallaxe zeichnet ihren
  // Ken Burns selbst.
  bool get _kbActive =>
      !_reduced &&
      !_shown.still &&
      _shown.kind != StageKind.video &&
      !_parallax &&
      _pictureOf(_shown) != null;

  bool get _parallax =>
      StageParallax.wants(_shown, reduced: _reduced) &&
      (widget.layers[StageSlot.scene]?.contains(parallaxLayer) ?? false);

  void _syncKb() {
    if (_kbActive) {
      if (!_kb.isAnimating) _kb.repeat(reverse: true);
    } else if (_kb.isAnimating || _kb.value != 0) {
      _kb.stop();
      _kb.value = 0;
    }
  }

  Event? _pictureOf(StageState s) {
    // Ein Clip ohne Bild danach zeichnet der Platz [StageSlot.scene].
    if (s.kind == StageKind.video && s.after == null) return null;
    if (s.kind == StageKind.empty || s.kind == StageKind.text) return null;
    return s.standingPicture(_c.room);
  }

  /// Das Bild, mit dem eine Szene beginnt (zum Vorladen): beim Rückblick
  /// die erste Folie, beim Clip keins (er zeigt beim Laden sein
  /// Vorschaubild; `after` braucht er erst am Ende).
  Event? _firstPictureOf(StageState s) {
    if (s.kind == StageKind.video) return null;
    if (s.kind == StageKind.slides) {
      for (final (i, slide) in s.slides.indexed) {
        final image = slide.image;
        if (image != null) return s.mediaEvent(_c.room, image, 'slide$i');
      }
      return null;
    }
    return _pictureOf(s);
  }

  List<Widget> _slot(BuildContext context, StageSlot slot) => [
    for (final build in widget.layers[slot] ?? const <StageLayerBuilder>[])
      ?build(context, _c),
  ];

  /// Bild, Overlay, Effekt und mitdriftende Schichten einer Szene.
  Widget _scene(BuildContext context, StageState s, {required bool current}) {
    Widget? picture;
    if (current) {
      for (final build in widget.layers[StageSlot.scene] ?? const []) {
        picture = build(context, _c);
        if (picture != null) break;
      }
    }
    final event = picture == null ? _pictureOf(s) : null;
    if (event != null) picture = widget.pictureBuilder(context, event);
    final overlay = s.overlay;
    final seed = s.sceneEventId ?? '';
    return Stack(
      fit: StackFit.expand,
      children: [
        ?picture,
        if (overlay != null) StageOverlay(kind: overlay, seed: seed),
        if (s.fx != null) StageFx(fx: s.fx!),
        if (current) ..._slot(context, StageSlot.drifting),
      ],
    );
  }

  static Widget _drift(double t, bool flip, Widget child) {
    final k = Curves.easeInOut.transform(t);
    final sign = flip ? 1.0 : -1.0;
    return FractionalTranslation(
      translation: Offset(sign * 0.01 * k, sign * 0.006 * k),
      child: Transform.scale(scale: 1 + 0.06 * k, child: child),
    );
  }

  /// Rüttelt wie `@keyframes shake` im Studio (Pixel je Anteil der Zeit).
  static const _shakeFrames = [
    (0.0, 0.0, 0.0),
    (0.1, -2.0, 1.0),
    (0.2, 4.0, -2.0),
    (0.3, -7.0, 3.0),
    (0.4, 7.0, -3.0),
    (0.5, -7.0, 3.0),
    (0.6, 7.0, -3.0),
    (0.7, -7.0, 3.0),
    (0.8, 4.0, -2.0),
    (0.9, -2.0, 1.0),
    (1.0, 0.0, 0.0),
  ];
  static const _shakeCurve = Cubic(0.36, 0.07, 0.19, 0.97);

  static Offset _shakeAt(double v) {
    if (v <= 0 || v >= 1) return Offset.zero;
    final t = _shakeCurve.transform(v);
    for (var i = 1; i < _shakeFrames.length; i++) {
      final (t1, x1, y1) = _shakeFrames[i];
      if (t <= t1) {
        final (t0, x0, y0) = _shakeFrames[i - 1];
        final k = (t - t0) / (t1 - t0);
        return Offset(x0 + (x1 - x0) * k, y0 + (y1 - y0) * k);
      }
    }
    return Offset.zero;
  }

  @override
  Widget build(BuildContext context) {
    // Lädt das Bild der neuen Szene noch, bleibt die gezeigte stehen.
    final s = _preloadingScene != null ? _shown : _c.stage;
    // Die Schichten bauen unter dem Scope (mit dessen Context).
    return ColoredBox(
      color: AppColors.of(context).mediaBackground,
      child: StageScope(
        shown: s,
        pictureBuilder: widget.pictureBuilder,
        reduced: _reduced,
        liveChangeId: _liveChangeId,
        kenBurnsFlip: _kbFlip,
        child: Builder(builder: (context) => _build(context, s)),
      ),
    );
  }

  Widget _build(BuildContext context, StageState s) {
    final old = _old;
    final oldKb = _oldKb;
    final current = _scene(context, s, current: true);
    final oldScene = old == null ? null : _scene(context, old, current: false);
    final weather = StageWeather(kind: s.weather);
    final kbActive = _kbActive;
    // Einmal je Aufbau, nicht in jedem Ken-Burns-Bild.
    final overWeather = _slot(context, StageSlot.overWeather);
    // Die Karte & Co. der ausgehenden Szene blenden mit ihr aus.
    final oldOverWeather = old == null || oldKb == null
        ? null
        : StageScope(
            shown: old,
            pictureBuilder: widget.pictureBuilder,
            reduced: _reduced,
            liveChangeId: null,
            kenBurnsFlip: oldKb.flip,
            child: Builder(
              builder: (context) => Stack(
                fit: StackFit.expand,
                children: _slot(context, StageSlot.overWeather),
              ),
            ),
          );

    // Jedes Kind trägt einen festen Key und immer dieselbe Hülle
    // (Opacity → Drift): sonst ordnet Flutter die Elemente am Anfang und
    // Ende eines Übergangs falsch zu, das Bild lädt neu und das Wetter
    // springt.
    final stage = AnimatedBuilder(
      animation: Listenable.merge([_tx, _kb]),
      builder: (context, _) {
        final (oldO, newO, cardO) = _txOpacity();
        final t = kbActive ? _kb.value : 0.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            if (oldScene != null && oldKb != null)
              Opacity(
                key: ValueKey('scene-${old!.sceneEventId}'),
                opacity: oldO,
                child: _drift(oldKb.t, oldKb.flip, oldScene),
              ),
            Opacity(
              key: ValueKey('scene-${s.sceneEventId}'),
              opacity: newO,
              child: _drift(t, _kbFlip, current),
            ),
            if (kbActive)
              const SizedBox.shrink(key: PresentationStage.kenBurnsKey),
            // Das Wetter bleibt über den Übergang und driftet mit.
            KeyedSubtree(
              key: const ValueKey('stage-weather'),
              child: _drift(t, _kbFlip, weather),
            ),
            if (oldOverWeather != null)
              Opacity(
                key: ValueKey('stage-over-weather-${old!.sceneEventId}'),
                opacity: oldO,
                child: oldOverWeather,
              ),
            // Die Karte & Co. blenden mit der Szene ein (wie die
            // Bildunterschrift); die Hülle bleibt immer gleich, damit ihr
            // State (Tippen, Gleiten) hält.
            Opacity(
              key: const ValueKey('stage-over-weather'),
              opacity: newO,
              child: Stack(fit: StackFit.expand, children: overWeather),
            ),
            Opacity(
              key: const ValueKey('stage-caption'),
              opacity: newO,
              child: Padding(
                padding: EdgeInsets.only(bottom: widget.captionInset),
                child: _StageCaption(stage: s, showTitle: widget.showTitle),
              ),
            ),
            if (cardO > 0)
              Opacity(
                key: PresentationStage.titleCardKey,
                opacity: cardO,
                child: _TitleCard(title: s.title ?? ''),
              ),
          ],
        );
      },
    );

    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedBuilder(
            key: const ValueKey('stage-scene-layer'),
            animation: _shake,
            builder: (context, child) => Transform.translate(
              offset: _shakeAt(_shake.value),
              child: child,
            ),
            child: stage,
          ),
          _LowVignette(
            key: const ValueKey('stage-vignette-layer'),
            active: _c.status.entries.any((e) => e.isLow),
            reduced: _reduced,
          ),
          ..._slot(context, StageSlot.hud),
          Positioned(
            key: const ValueKey('stage-typing-layer'),
            top: 8,
            left: 0,
            right: 0,
            child: Center(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.medium),
                child: _c.gmBusy
                    ? _TypingPill(
                        key: PresentationStage.typingKey,
                        doing: _c.gmDoing,
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
          AnimatedSwitcher(
            key: const ValueKey('stage-pause-layer'),
            duration: Motion.of(context, Motion.medium),
            child: _c.paused
                ? const _PauseOverlay(key: PresentationStage.pauseKey)
                : const SizedBox.shrink(),
          ),
          ..._slot(context, StageSlot.front),
          IgnorePointer(
            key: const ValueKey('stage-flash-layer'),
            child: AnimatedBuilder(
              animation: _flash,
              builder: (context, _) {
                final v = _flash.value;
                if (v <= 0 || v >= 1) return const SizedBox.shrink();
                final start = _softFlash ? 0.3 : 0.9;
                final a = start * (1 - Curves.easeOut.transform(v));
                return ColoredBox(
                  color: StagePalette.light.withValues(alpha: a),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Was die Schichten der Bühne von ihr wissen müssen: den gezeigten Stand
/// (während ein Bild vorlädt noch der alte, nicht `controller.stage`), wie
/// Bilder gezeichnet werden, reduzierte Bewegung und welcher Stand live kam.
class StageScope extends InheritedWidget {
  /// Der Stand, den die Bühne gerade zeigt.
  final StageState shown;

  /// Zeichnet Bilder (Folien, Karte, Avatare, Bild nach dem Clip).
  final StagePictureBuilder pictureBuilder;

  final bool reduced;

  /// [StageState.changeEventId] der letzten Änderung, die diese Bühne live
  /// gesehen hat; null nach dem Öffnen. Eine Schicht hält beim Entstehen
  /// fest, ob ihr Stand live kam ([isLive]): der Controller setzt
  /// `animateStage` beim nächsten Refold wieder auf false.
  final String? liveChangeId;

  /// Richtung des Ken Burns der gezeigten Szene (wechselt je Szene).
  final bool kenBurnsFlip;

  const StageScope({
    required this.shown,
    required this.pictureBuilder,
    required this.reduced,
    required this.liveChangeId,
    this.kenBurnsFlip = false,
    required super.child,
    super.key,
  });

  static StageScope of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StageScope>()!;

  /// Kam der gezeigte Stand live an?
  bool get isLive =>
      liveChangeId != null && liveChangeId == shown.changeEventId;

  /// Zeichnet die Bilder mit dem Standard ([MxcImage])?
  bool get defaultPictures =>
      identical(pictureBuilder, PresentationStage.defaultPicture);

  @override
  bool updateShouldNotify(StageScope old) =>
      old.shown.changeEventId != shown.changeEventId ||
      !identical(old.shown, shown) ||
      old.pictureBuilder != pictureBuilder ||
      old.reduced != reduced ||
      old.liveChangeId != liveChangeId ||
      old.kenBurnsFlip != kenBurnsFlip;
}

/// Test-Keys der Bildunterschrift.
abstract final class StageCaption {
  /// Text einer Textszene als Band unten (wenn eine Karte da ist).
  static const bandKey = ValueKey('stage-caption-band');

  /// Anteil der Bühnenhöhe, den das Band höchstens nimmt.
  static const bandShare = 0.3;
}

/// Titel unten über einem Verlauf, oder Titel und Text groß (Textszene,
/// `show_text`); mit Karte Titel und Text als Band unten.
class _StageCaption extends StatelessWidget {
  final StageState stage;
  final bool showTitle;

  const _StageCaption({required this.stage, required this.showTitle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final title = stage.title?.trim() ?? '';
    final text = stage.text.trim();
    final shadows = [
      Shadow(color: Colors.black.withAlpha(217), blurRadius: 3),
      Shadow(color: Colors.black.withAlpha(153), blurRadius: 12),
    ];
    final textScene =
        stage.kind == StageKind.text || (stage.showText && text.isNotEmpty);
    // Mit Karte wird der Text ein Band unten, damit die Karte sichtbar
    // bleibt (die Karte füllt in einer Textszene die Bühne).
    if (textScene &&
        stage.map?.image != null &&
        (title.isNotEmpty || text.isNotEmpty)) {
      return IgnorePointer(
        child: LayoutBuilder(
          builder: (context, box) => Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              key: StageCaption.bandKey,
              width: double.infinity,
              // Höchstens ein Drittel der Bühne; längerer Text wird kleiner
              // statt abgeschnitten.
              constraints: BoxConstraints(
                maxHeight: (box.maxHeight * StageCaption.bandShare).clamp(
                  64.0,
                  double.infinity,
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Colors.black.withAlpha(199)],
                  stops: const [0, 0.35],
                ),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: (box.maxWidth - 32).clamp(1, 900),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title.isNotEmpty)
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: colors.onMedia,
                            fontWeight: FontWeight.w600,
                            shadows: shadows,
                          ),
                        ),
                      if (text.isNotEmpty)
                        Text(
                          text,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: colors.onMedia,
                            shadows: shadows,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (textScene && (title.isNotEmpty || text.isNotEmpty)) {
      return ColoredBox(
        color: stage.kind == StageKind.text
            ? colors.mediaBackground
            : Colors.black.withAlpha(178),
        child: LayoutBuilder(
          builder: (context, box) => Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: (box.maxWidth - 32).clamp(1, 900),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (title.isNotEmpty)
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineMedium?.copyWith(
                            color: colors.onMedia,
                            fontWeight: FontWeight.w600,
                            shadows: shadows,
                          ),
                        ),
                      if (title.isNotEmpty && text.isNotEmpty)
                        const SizedBox(height: 12),
                      if (text.isNotEmpty)
                        Text(
                          text,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge?.copyWith(
                            color: colors.onMedia,
                            height: 1.35,
                            shadows: shadows,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    if (!showTitle || title.isEmpty || stage.kind == StageKind.empty) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 12),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black.withAlpha(199)],
              stops: const [0, 0.45],
            ),
          ),
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleLarge?.copyWith(
              color: colors.onMedia,
              fontWeight: FontWeight.w600,
              shadows: shadows,
            ),
          ),
        ),
      ),
    );
  }
}

/// Titelkarte im Übergang `title`: schwarz, der Titel groß in der Mitte.
class _TitleCard extends StatelessWidget {
  final String title;

  const _TitleCard({required this.title});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return ColoredBox(
      color: colors.mediaBackground,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.displaySmall?.copyWith(
                color: colors.onMedia,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Roter, pulsierender Rand (2,6 s), wenn ein Held wenig Leben hat.
class _LowVignette extends StatefulWidget {
  final bool active;
  final bool reduced;

  const _LowVignette({required this.active, required this.reduced, super.key});

  @override
  State<_LowVignette> createState() => _LowVignetteState();
}

class _LowVignetteState extends State<_LowVignette>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_LowVignette old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && !widget.reduced) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedOpacity(
      opacity: widget.active ? 1 : 0,
      duration: widget.reduced
          ? Duration.zero
          : const Duration(milliseconds: 1200),
      child: !widget.active
          ? const SizedBox.expand()
          : FadeTransition(
              key: PresentationStage.vignetteKey,
              opacity: Tween<double>(begin: 1, end: 0.55).animate(
                CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    radius: 0.8,
                    colors: [
                      Colors.transparent,
                      StagePalette.danger.withValues(alpha: 0.55),
                    ],
                    stops: const [0.55, 1],
                  ),
                ),
                child: const SizedBox.expand(),
              ),
            ),
    ),
  );
}

/// „Spielleitung schreibt …“ oben auf der Bühne, oder woran sie gerade ist („malt ein Bild …“).
class _TypingPill extends StatelessWidget {
  final String doing;
  const _TypingPill({super.key, this.doing = ''});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = L10n.of(context);
    final (icon, text) = switch (doing) {
      'speaking' => (Icons.record_voice_over, l10n.presentationGmSpeaking),
      'drawing' => (Icons.brush, l10n.presentationGmDrawing),
      'sound' => (Icons.music_note, l10n.presentationGmSound),
      'reading' => (Icons.menu_book, l10n.presentationGmReading),
      'thinking' => (Icons.psychology, l10n.presentationGmThinking),
      _ => (Icons.edit_note, l10n.presentationGmTyping),
    };
    return Material(
      color: scheme.inverseSurface.withValues(alpha: 0.85),
      shape: const StadiumBorder(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: scheme.onInverseSurface),
            const SizedBox(width: 6),
            Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(color: scheme.onInverseSurface),
            ),
          ],
        ),
      ),
    );
  }
}

/// Das Spiel ist pausiert: die Bühne abgedunkelt, ein Pause-Zeichen.
class _PauseOverlay extends StatelessWidget {
  const _PauseOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return ColoredBox(
      color: Colors.black.withAlpha(150),
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.pause_circle_outline, size: 56, color: colors.onMedia),
              const SizedBox(height: 8),
              Text(
                L10n.of(context).presentationPaused,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(color: colors.onMedia),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
