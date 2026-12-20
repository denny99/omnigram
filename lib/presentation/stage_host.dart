// Messenger (Präsentation): die Bühne im Personen-Chat. Der Host besitzt den
// PresentationController des Raums (Start in initState, dispose beim
// Verlassen), zeigt die Bühne über dem Verlauf in 16:9 (mindestens 180 px,
// höchstens 30 % der Höhe, einklappbar; bei offener Tastatur nur die
// Titelleiste, damit die Eingabe frei bleibt) und öffnet sie auf Tipp, am Handy
// im Querformat von selbst, im Vollbild: mit der letzten Zeile der
// Erzählung als Untertitel, den Antwortvorschlägen und einer kleinen
// Eingabe.
import 'dart:async';

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:fluffychat/presentation/stage_voice.dart';
import 'package:fluffychat/suggestions/suggestion_chips.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Die rohen Events des Raums (neueste zuerst), für die Vorschläge.
typedef StageEvents = Iterable<Event> Function();

class PresentationStageHost extends StatefulWidget {
  final Room room;

  /// Eingabe der Seite; das Vollbild schreibt hinein, damit der Entwurf
  /// derselbe bleibt.
  final TextEditingController input;

  /// Sendet, was in [input] steht, über den Weg der Seite.
  final Future<void> Function() onSend;
  final StageEvents events;

  /// Nur für Tests: ein fertiger Controller statt eines eigenen.
  final PresentationController? controller;
  final StagePictureBuilder pictureBuilder;

  /// Lädt ein neues Bild vor dem Übergang (siehe [PresentationStage.precache]).
  final StagePicturePrecache? precache;

  /// Weitere Schichten der Bühne (siehe [StageSlot]), im Chat und im
  /// Vollbild.
  final Map<StageSlot, List<StageLayerBuilder>> layers;

  /// Fremder Spieltisch (siehe [PresentationController.foreign]).
  final bool foreign;

  const PresentationStageHost({
    required this.room,
    required this.input,
    required this.onSend,
    required this.events,
    this.controller,
    this.pictureBuilder = PresentationStage.defaultPicture,
    this.precache,
    this.layers = const {},
    this.foreign = false,
    super.key,
  });

  /// Die eingeklappte Titelleiste.
  static const barKey = ValueKey('stage-bar');

  @override
  State<PresentationStageHost> createState() => _PresentationStageHostState();
}

class _PresentationStageHostState extends State<PresentationStageHost>
    with WidgetsBindingObserver {
  late final PresentationController _controller =
      widget.controller ??
      PresentationController(widget.room, foreign: widget.foreign);
  bool _collapsed = false;
  Route<void>? _route;
  NavigatorState? _navigator;
  bool _wasLandscapePhone = false;

  /// Die Tastatur ist offen: die Bühne steht nur als Titelleiste da.
  bool _keyboard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.controller == null) unawaited(_controller.start());
  }

  /// Ob die Tastatur offen ist. Das Scaffold des Chats nimmt die Insets aus
  /// dem MediaQuery seines Körpers (resizeToAvoidBottomInset), darum zählt
  /// auch der View selbst.
  bool _keyboardOpen() =>
      MediaQuery.viewInsetsOf(context).bottom > 0 ||
      View.of(context).viewInsets.bottom > 0;

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final open = _keyboardOpen();
    if (open != _keyboard) setState(() => _keyboard = open);
  }

  /// Aufklappen; bei offener Tastatur geht sie dafür zu.
  void _expand() {
    if (_keyboard) FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _collapsed = false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboard = _keyboardOpen();
    final landscapePhone = isLandscapePhone(context);
    if (landscapePhone && !_wasLandscapePhone && _route == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _route == null && isLandscapePhone(context)) {
          _openFullscreen(auto: true);
        }
      });
    }
    _wasLandscapePhone = landscapePhone;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Erst nach dem Frame: removeRoute ruft setState im Overlay, und das
    // Vollbild meldet sich beim Controller erst beim eigenen dispose ab.
    final route = _route, navigator = _navigator;
    final owned = widget.controller == null ? _controller : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (route != null && route.isActive && navigator != null) {
        navigator.removeRoute(route);
        WidgetsBinding.instance.addPostFrameCallback((_) => owned?.dispose());
      } else {
        owned?.dispose();
      }
    });
    super.dispose();
  }

  /// Handy (kurze Seite < 600) im Querformat.
  static bool isLandscapePhone(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width > size.height && size.shortestSide < 600;
  }

  Future<void> _openFullscreen({bool auto = false}) async {
    // Messenger: der Personen-Chat liegt in einer ShellRoute; das Vollbild
    // gehört über alles, nicht nur über die Chat-Spalte.
    final navigator = _navigator = Navigator.of(context, rootNavigator: true);
    final route = _route = PageRouteBuilder<void>(
      transitionDuration: Motion.of(context, Motion.medium),
      reverseTransitionDuration: Motion.of(context, Motion.exit),
      pageBuilder: (context, _, _) => PresentationFullscreen(
        controller: _controller,
        input: widget.input,
        onSend: widget.onSend,
        events: widget.events,
        pictureBuilder: widget.pictureBuilder,
        precache: widget.precache,
        layers: widget.layers,
        closeOnPortrait: auto,
      ),
      transitionsBuilder: (context, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );
    await navigator.push(route);
    if (mounted) _route = null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final colors = AppColors.of(context);
    // Bühne und Vorschläge zusammen höchstens etwa 40 % der Höhe.
    final maxHeight = MediaQuery.sizeOf(context).height * 0.3;
    final collapsed = _collapsed || _keyboard;
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => AnimatedSize(
        duration: Motion.of(context, Motion.medium),
        curve: Motion.curve,
        alignment: Alignment.topCenter,
        child: collapsed
            ? Material(
                key: PresentationStageHost.barKey,
                color: colors.mediaBackground,
                child: InkWell(
                  onTap: _expand,
                  child: SizedBox(
                    height: 40,
                    child: Row(
                      children: [
                        const SizedBox(width: 16),
                        Icon(Icons.theaters, size: 18, color: colors.onMedia),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _controller.stage.title?.trim().isNotEmpty == true
                                ? _controller.stage.title!.trim()
                                : l10n.presentationStage,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.onMedia),
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.presentationExpandStage,
                          color: colors.onMedia,
                          icon: const Icon(Icons.expand_more),
                          onPressed: _expand,
                        ),
                      ],
                    ),
                  ),
                ),
              )
            : LayoutBuilder(
                builder: (context, box) {
                  final height = (box.maxWidth * 9 / 16).clamp(
                    maxHeight < 180 ? maxHeight : 180.0,
                    maxHeight,
                  );
                  return SizedBox(
                    height: height,
                    width: double.infinity,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Semantics(
                          button: true,
                          label: l10n.presentationOpenFullscreen,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _openFullscreen,
                            child: PresentationStage(
                              controller: _controller,
                              pictureBuilder: widget.pictureBuilder,
                              precache: widget.precache,
                              layers: widget.layers,
                            ),
                          ),
                        ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _StageButton(
                                tooltip: l10n.presentationOpenFullscreen,
                                icon: Icons.fullscreen,
                                onPressed: _openFullscreen,
                              ),
                              _StageButton(
                                tooltip: l10n.presentationCollapseStage,
                                icon: Icons.expand_less,
                                onPressed: () =>
                                    setState(() => _collapsed = true),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}

/// Kleiner runder Knopf über der Bühne.
class _StageButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;

  const _StageButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: Colors.black.withAlpha(110),
        foregroundColor: colors.onMedia,
      ),
      icon: Icon(icon, size: 20),
    );
  }
}

/// Die Bühne im Vollbild mit Untertiteln, Vorschlägen und Eingabe.
class PresentationFullscreen extends StatefulWidget {
  final PresentationController controller;
  final TextEditingController input;
  final Future<void> Function() onSend;
  final StageEvents events;
  final StagePictureBuilder pictureBuilder;
  final StagePicturePrecache? precache;
  final Map<StageSlot, List<StageLayerBuilder>> layers;

  /// Von selbst im Querformat geöffnet: im Hochformat wieder schließen.
  final bool closeOnPortrait;

  /// Spielt die Stimme einer Antwort ab (Tests geben eine Attrappe).
  final StageVoice Function() voice;

  const PresentationFullscreen({
    required this.controller,
    required this.input,
    required this.onSend,
    required this.events,
    this.pictureBuilder = PresentationStage.defaultPicture,
    this.precache,
    this.layers = const {},
    this.closeOnPortrait = false,
    this.voice = _justAudio,
    super.key,
  });

  static StageVoice _justAudio() => JustAudioStageVoice();

  /// Die Stimme stumm: gilt für jedes Vollbild, bis man sie wieder anmacht.
  static final muted = ValueNotifier<bool>(false);

  static const muteKey = ValueKey('stage-mute');

  /// Wann die Abschnitte einer Antwort enden, ab ihrem Eintreffen: jeder
  /// steht seine `seconds` (ohne: nach seiner Länge geschätzt). Ohne
  /// Abschnitte ein Eintrag, die Lesezeit der Zeile.
  static List<Duration> partEnds(NarrationLine line) {
    final parts = line.line?.parts ?? const <LinePart>[];
    if (parts.isEmpty) return [readingTime(line)];
    var end = Duration.zero;
    return [
      for (final p in parts)
        end += readingTime(
          NarrationLine(LineBlock(seconds: p.seconds), p.text),
        ),
    ];
  }

  /// Wie lange eine Zeile ohne `seconds` steht: 2,5 s + 60 ms je Zeichen,
  /// höchstens 12 s.
  static Duration readingTime(NarrationLine line) {
    final parts = line.line?.parts ?? const <LinePart>[];
    final seconds = line.seconds;
    if ((seconds == null || seconds <= 0) && parts.isNotEmpty) {
      return partEnds(line).last;
    }
    if (seconds != null && seconds > 0) {
      return Duration(milliseconds: (seconds * 1000).round());
    }
    final ms = 2500 + 60 * line.text.length;
    return Duration(milliseconds: ms.clamp(2500, 12000));
  }

  static const subtitleKey = ValueKey('stage-subtitle');

  @override
  State<PresentationFullscreen> createState() => _PresentationFullscreenState();
}

class _PresentationFullscreenState extends State<PresentationFullscreen> {
  final _focus = FocusNode();
  PresentationMoment<NarrationLine>? _line;
  String? _lineId;
  Timer? _lineTimer;

  /// Der Abschnitt der Antwort, der gerade als Untertitel steht.
  int _part = 0;

  late final StageVoice _voice = widget.voice();

  /// Antworten, deren Stimme schon lief (oder beim Öffnen schon da war):
  /// jede spielt höchstens einmal von selbst.
  final _played = <String>{};

  @override
  void initState() {
    super.initState();
    // Was beim Öffnen schon steht, spielt nicht von selbst (es kam nicht
    // live in diesem Vollbild an).
    final open = widget.controller.line?.event.eventId;
    if (open != null) _played.add(open);
    widget.controller.addListener(_onChange);
    PresentationFullscreen.muted.addListener(_onMute);
    _onChange();
  }

  void _onMute() {
    if (PresentationFullscreen.muted.value) _voice.stop();
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.closeOnPortrait) {
      final size = MediaQuery.sizeOf(context);
      if (size.height > size.width) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).maybePop();
        });
      }
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    PresentationFullscreen.muted.removeListener(_onMute);
    _lineTimer?.cancel();
    _voice.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Eine neue Zeile steht mindestens ihre Lesezeit, oder bis die nächste
  /// kommt.
  void _onChange() {
    final line = widget.controller.line;
    final id = line?.event.eventId;
    if (id != _lineId) {
      _lineId = id;
      _line = line;
      _step();
      // Die Stimme einer live angekommenen Antwort spielt einmal von selbst
      // (live beim Eintreffen festgehalten: PresentationMoment.live).
      if (line != null &&
          line.live &&
          _line != null &&
          line.event.messageType == MessageTypes.Audio &&
          !PresentationFullscreen.muted.value &&
          _played.add(line.event.eventId)) {
        _voice.play(line.event);
      }
    }
    if (mounted) setState(() {});
  }

  /// Der Abschnitt, der jetzt dran ist, und ein Wecker für den nächsten; eine
  /// Zeile von vorhin steht nur noch ihre Restzeit.
  void _step() {
    _lineTimer?.cancel();
    final line = _line;
    if (line == null) return;
    final elapsed = DateTime.now().difference(line.arrivedAt);
    final ends = PresentationFullscreen.partEnds(line.block);
    if (elapsed >= ends.last) {
      _line = null;
      return;
    }
    var i = 0;
    while (i < ends.length - 1 && elapsed >= ends[i]) {
      i++;
    }
    _show(i, ends[i] - elapsed, ends);
  }

  /// Abschnitt [i] für [left]; danach der nächste (jeder seine Zeit), nach
  /// dem letzten verschwindet der Untertitel.
  void _show(int i, Duration left, List<Duration> ends) {
    _part = i;
    _lineTimer = Timer(left, () {
      if (!mounted) return;
      setState(() {
        if (i + 1 < ends.length) {
          _show(i + 1, ends[i + 1] - ends[i], ends);
        } else {
          _line = null;
        }
      });
    });
  }

  /// Höhe von Vorschlägen und Eingabe unten (samt sicherem Rand), damit die
  /// Bildunterschrift darüber steht statt darunter.
  final _bottomKey = GlobalKey();
  double _bottomHeight = 0;

  void _measureBottom() {
    final box = _bottomKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !mounted) return;
    final h = box.size.height + MediaQuery.paddingOf(context).bottom;
    if ((h - _bottomHeight).abs() > 0.5) setState(() => _bottomHeight = h);
  }

  Future<void> _send() async {
    if (widget.input.text.trim().isEmpty) return;
    await widget.onSend();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureBottom());
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final line = _line;
    final parts = line?.block.line?.parts ?? const <LinePart>[];
    final part = parts.isEmpty ? null : parts[_part.clamp(0, parts.length - 1)];
    final muted = PresentationFullscreen.muted.value;
    final c = widget.controller;
    return Scaffold(
      backgroundColor: colors.mediaBackground,
      body: Stack(
        fit: StackFit.expand,
        children: [
          PresentationStage(
            controller: c,
            pictureBuilder: widget.pictureBuilder,
            precache: widget.precache,
            layers: widget.layers,
            showTitle: line == null,
            captionInset: _bottomHeight,
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: l10n.close,
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black.withAlpha(110),
                          foregroundColor: colors.onMedia,
                        ),
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const Spacer(),
                      IconButton(
                        key: PresentationFullscreen.muteKey,
                        tooltip: muted
                            ? l10n.presentationUnmuteVoice
                            : l10n.presentationMuteVoice,
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.black.withAlpha(110),
                          foregroundColor: colors.onMedia,
                        ),
                        icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
                        onPressed: () =>
                            PresentationFullscreen.muted.value = !muted,
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.medium),
                  child: line == null
                      ? const SizedBox.shrink()
                      : part != null
                      ? _Subtitle(
                          key: ValueKey('${line.event.eventId}#$_part'),
                          speaker: part.who,
                          text: part.text,
                        )
                      : _Subtitle(
                          key: ValueKey(line.event.eventId),
                          speaker:
                              line.block.line?.who ??
                              line.event.senderFromMemoryOrFallback
                                  .calcDisplayname(),
                          text: line.block.text,
                        ),
                ),
                Column(
                  key: _bottomKey,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SuggestionChips(room: c.room, events: widget.events()),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                      child: Material(
                        color: theme.colorScheme.surfaceContainerHigh
                            .withValues(alpha: 0.92),
                        shape: const StadiumBorder(),
                        child: Row(
                          children: [
                            const SizedBox(width: 16),
                            Expanded(
                              child: TextField(
                                controller: widget.input,
                                focusNode: _focus,
                                minLines: 1,
                                maxLines: 3,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => _send(),
                                decoration: InputDecoration(
                                  hintText: l10n.writeAMessage,
                                  border: InputBorder.none,
                                  isDense: true,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: l10n.send,
                              icon: const Icon(Icons.send),
                              color: theme.colorScheme.primary,
                              onPressed: _send,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Untertitel: Sprecher und Zeile über einem dunklen Grund.
class _Subtitle extends StatelessWidget {
  final String speaker;
  final String text;

  const _Subtitle({required this.speaker, required this.text, super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    return Container(
      key: PresentationFullscreen.subtitleKey,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      constraints: const BoxConstraints(maxWidth: 900),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(170),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (speaker.isNotEmpty)
            Text(
              speaker,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primaryFixedDim,
                fontWeight: FontWeight.w600,
              ),
            ),
          Text(
            text,
            textAlign: TextAlign.center,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(color: colors.onMedia),
          ),
        ],
      ),
    );
  }
}
