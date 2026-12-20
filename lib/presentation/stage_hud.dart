// Messenger (Präsentation): die HUD-Schichten der Bühne, gebaut nach dem
// Spielerfenster von D&D Studio (players.html): Würfel (`showRoll`), Werte
// der Helden und Gegner (`showStatus`) und wer dran ist (`showSpot`).
import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_palette.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Ab dieser Breite der Bühne gelten die Werte nicht mehr als „Telefon“
/// (dort lassen sie sich zu einem Knopf zuklappen).
const double kStageCompactWidth = 600;

/// Würfe, die live ankommen: die Würfel flackern [RollBlock.flicker] lang,
/// dann stehen die Werte, die Summe und das Urteil; das Ergebnis bleibt
/// [life] lang. Mehrere Würfe hintereinander stapeln sich (die älteren klein
/// darüber). Würfe, die schon beim Öffnen da waren, zeigt die Bühne nicht.
class StageDice extends StatefulWidget {
  final PresentationController controller;

  const StageDice({required this.controller, super.key});

  /// Wie lange das Ergebnis nach dem Flackern stehen bleibt.
  static const life = Duration(seconds: 8);

  /// Key des Wurfs mit Event-ID [eventId] (Tests).
  static ValueKey<String> rollKey(String eventId) =>
      ValueKey('stage-dice-$eventId');

  /// Key der Ergebniszeile (Summe, Urteil) eines Wurfs (Tests).
  static ValueKey<String> resultKey(String eventId) =>
      ValueKey('stage-dice-result-$eventId');

  @override
  State<StageDice> createState() => _StageDiceState();
}

class _Roll {
  final String id;
  final RollBlock block;
  final Duration flicker;
  final AnimationController clock;

  _Roll(this.id, this.block, this.flicker, this.clock);

  Duration get total => flicker + StageDice.life;

  Duration get elapsed => total * clock.value;

  bool get settled => elapsed >= flicker;
}

class _StageDiceState extends State<StageDice> with TickerProviderStateMixin {
  final _rolls = <_Roll>[];
  final _seen = <String>{};
  bool _reduced = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_check);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = Motion.reduced(context);
    if (!_started) {
      _started = true;
      _check(rebuild: false);
    }
  }

  @override
  void didUpdateWidget(StageDice old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_check);
      widget.controller.addListener(_check);
      _check();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_check);
    for (final r in _rolls) {
      r.clock.dispose();
    }
    super.dispose();
  }

  /// Ein neuer Wurf? Nur live angekommene; die Zeit läuft ab der Ankunft,
  /// damit ein später geöffnetes Vollbild denselben Wurf nicht neu würfelt.
  void _check({bool rebuild = true}) {
    final moment = widget.controller.roll;
    if (moment == null || !moment.live) return;
    final id = moment.event.eventId;
    if (!_seen.add(id)) return;
    final flicker = _reduced ? Duration.zero : moment.block.flicker;
    final total = flicker + StageDice.life;
    final elapsed = DateTime.now().difference(moment.arrivedAt);
    if (elapsed >= total) return;
    final clock = AnimationController(vsync: this, duration: total);
    final roll = _Roll(id, moment.block, flicker, clock);
    clock.addStatusListener((status) {
      if (status != AnimationStatus.completed || !mounted) return;
      setState(() => _rolls.remove(roll));
      clock.dispose();
    });
    final start = elapsed.isNegative
        ? 0.0
        : elapsed.inMicroseconds / total.inMicroseconds;
    clock.forward(from: start);
    _rolls.add(roll);
    // Höchstens drei: der älteste geht.
    if (_rolls.length > 3) _rolls.removeAt(0).clock.dispose();
    if (rebuild && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (_rolls.isEmpty) return const SizedBox.shrink();
    final newest = _rolls.last;
    return IgnorePointer(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final r in _rolls)
                  if (r != newest)
                    Padding(
                      key: StageDice.rollKey(r.id),
                      padding: const EdgeInsets.only(bottom: 6),
                      child: _RollResult(roll: r, compact: true),
                    ),
                AnimatedBuilder(
                  key: StageDice.rollKey(newest.id),
                  animation: newest.clock,
                  builder: (context, _) => _RollPanel(roll: newest),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Der aktuelle Wurf: Würfel und, sobald sie stehen, das Ergebnis.
class _RollPanel extends StatelessWidget {
  final _Roll roll;

  const _RollPanel({required this.roll});

  @override
  Widget build(BuildContext context) {
    final settled = roll.settled;
    // Beim Flackern wechseln die Seiten alle 80 ms (wie im Studio).
    final tick = roll.elapsed.inMilliseconds ~/ 80;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final (i, die) in roll.block.dice.indexed)
              _Die(
                sides: die.sides,
                value: settled
                    ? die.value
                    : die.sides > 0
                    ? 1 + stageRandom('${roll.id}#$i#$tick').nextInt(die.sides)
                    : die.value,
                dropped: settled && !die.kept,
              ),
          ],
        ),
        const SizedBox(height: 8),
        AnimatedOpacity(
          opacity: settled ? 1 : 0,
          duration: Motion.of(context, Motion.medium),
          child: _RollResult(roll: roll),
        ),
      ],
    );
  }
}

/// Ein Würfel: behaltene deutlich, verworfene blass und durchgestrichen.
class _Die extends StatelessWidget {
  final int sides;
  final int value;
  final bool dropped;

  const _Die({required this.sides, required this.value, required this.dropped});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final theme = Theme.of(context);
    return Opacity(
      opacity: dropped ? 0.4 : 1,
      child: Container(
        width: 52,
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.mediaBackground.withValues(alpha: 0.8),
          // Ein W20 steht auf der Spitze wie im Studio, die anderen eckig.
          borderRadius: BorderRadius.circular(sides == 20 ? 26 : 10),
          border: Border.all(
            color: dropped
                ? colors.onMedia.withValues(alpha: 0.5)
                : theme.colorScheme.primary,
            width: dropped ? 1 : 2,
          ),
        ),
        child: Text(
          '$value',
          style: theme.textTheme.titleLarge?.copyWith(
            color: colors.onMedia,
            fontWeight: FontWeight.bold,
            decoration: dropped ? TextDecoration.lineThrough : null,
            decorationColor: colors.onMedia,
          ),
        ),
      ),
    );
  }
}

/// Wer, was, Summe und Urteil eines Wurfs; [compact] für die älteren im
/// Stapel.
class _RollResult extends StatelessWidget {
  final _Roll roll;
  final bool compact;

  const _RollResult({required this.roll, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppColors.of(context);
    final b = roll.block;
    final verdictColor = switch (b.ok) {
      true => colors.success,
      false => theme.colorScheme.error,
      null => colors.onMedia,
    };
    final who = [b.who, b.label].whereType<String>().where((s) => s.isNotEmpty);
    final total = b.total;
    return Container(
      key: StageDice.resultKey(roll.id),
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 16,
        vertical: compact ? 4 : 8,
      ),
      decoration: BoxDecoration(
        color: colors.mediaBackground.withValues(alpha: compact ? 0.6 : 0.75),
        borderRadius: BorderRadius.circular(compact ? 12 : 16),
        border: Border.all(color: verdictColor.withValues(alpha: 0.7)),
      ),
      child: compact
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (who.isNotEmpty)
                  Text(
                    who.join(' – '),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onMedia,
                    ),
                  ),
                if (total != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '$total',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onMedia,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
                if (b.verdict case final v? when v.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    v,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: verdictColor,
                    ),
                  ),
                ],
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (who.isNotEmpty)
                  Text(
                    who.join(' – '),
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: colors.onMedia,
                    ),
                  ),
                if (total != null)
                  Text(
                    '$total',
                    style: theme.textTheme.displaySmall?.copyWith(
                      color: colors.onMedia,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                if (b.verdict case final v? when v.isNotEmpty)
                  Text(
                    v,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: verdictColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
    );
  }
}

/// Werte oben links: erst die Helden, unter einem dünnen Strich die Gegner.
/// Auf einer schmalen Bühne (Telefon) lassen sie sich zu einem kleinen
/// Knopf zuklappen, damit das Bild frei bleibt; dort beginnen sie
/// zugeklappt.
class StageStatus extends StatefulWidget {
  final PresentationController controller;

  const StageStatus({required this.controller, super.key});

  static const toggleKey = ValueKey('stage-status-toggle');
  static const listKey = ValueKey('stage-status-list');

  @override
  State<StageStatus> createState() => _StageStatusState();
}

class _StageStatusState extends State<StageStatus> {
  /// null = wie es zur Breite passt (Telefon zu, sonst offen).
  bool? _open;

  @override
  Widget build(BuildContext context) {
    final entries = widget.controller.status.entries;
    if (entries.isEmpty) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < kStageCompactWidth;
        final open = !compact || (_open ?? false);
        final heroes = entries.where((e) => !e.foe).toList();
        final foes = entries.where((e) => e.foe).toList();
        final anyLow = heroes.any((e) => e.isLow);
        return Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: compact ? box.maxWidth * 0.7 : 320,
                maxHeight: box.maxHeight - 16,
              ),
              child: !open
                  ? Material(
                      key: StageStatus.toggleKey,
                      color: scheme.inverseSurface.withValues(alpha: 0.85),
                      shape: CircleBorder(
                        side: anyLow
                            ? BorderSide(color: scheme.error, width: 2)
                            : BorderSide.none,
                      ),
                      child: IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: l10n.presentationShowStatus,
                        color: scheme.onInverseSurface,
                        icon: const Icon(Icons.favorite_outline, size: 18),
                        onPressed: () => setState(() => _open = true),
                      ),
                    )
                  : Material(
                      key: StageStatus.listKey,
                      color: scheme.inverseSurface.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(12),
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(8, 6, 4, 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      for (final e in heroes)
                                        _StatusRow(entry: e),
                                    ],
                                  ),
                                ),
                                if (compact)
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    tooltip: l10n.presentationHideStatus,
                                    color: scheme.onInverseSurface,
                                    icon: const Icon(Icons.close),
                                    onPressed: () =>
                                        setState(() => _open = false),
                                  ),
                              ],
                            ),
                            if (foes.isNotEmpty) ...[
                              if (heroes.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        l10n.presentationFoes,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(
                                              color: scheme.onInverseSurface
                                                  .withValues(alpha: 0.7),
                                            ),
                                      ),
                                      const SizedBox(width: 6),
                                      SizedBox(
                                        width: 48,
                                        child: Divider(
                                          height: 1,
                                          thickness: 1,
                                          color: scheme.onInverseSurface
                                              .withValues(alpha: 0.4),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              for (final e in foes) _StatusRow(entry: e),
                            ],
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// Eine Zeile: Name, Werte als kleine Chips, Zustände noch kleiner.
class _StatusRow extends StatelessWidget {
  final StatusEntry entry;

  const _StatusRow({required this.entry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.onInverseSurface;
    final name = entry.name.split(',').first.trim();
    return Padding(
      key: ValueKey('stage-status-${entry.name}'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Wrap(
        spacing: 4,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            name,
            style: theme.textTheme.labelMedium?.copyWith(
              color: entry.foe ? scheme.errorContainer : on,
              fontWeight: FontWeight.bold,
            ),
          ),
          for (final v in entry.values.entries)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
              decoration: BoxDecoration(
                color: on.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border:
                    StatusEntry.lifeLabels.contains(
                          v.key.trim().toLowerCase(),
                        ) &&
                        StatusEntry.lifeIsLow(v.value)
                    ? Border.all(color: scheme.error, width: 1.5)
                    : null,
              ),
              child: Text(
                '${v.key} ${v.value}',
                style: theme.textTheme.labelSmall?.copyWith(color: on),
              ),
            ),
          for (final c in entry.conditions)
            Text(
              c,
              style: theme.textTheme.labelSmall?.copyWith(
                color: on.withValues(alpha: 0.75),
                fontStyle: FontStyle.italic,
                fontSize: 10,
              ),
            ),
        ],
      ),
    );
  }
}

/// Wer dran ist: oben eine Pille mit Bild (wenn da), Name und Frage. Ohne
/// Spotlight nichts. Schreibt die Spielleitung gerade, rutscht sie unter
/// deren Hinweis.
class StageSpotlight extends StatelessWidget {
  final PresentationController controller;

  const StageSpotlight({required this.controller, super.key});

  static const pillKey = ValueKey('stage-spotlight-pill');

  @override
  Widget build(BuildContext context) {
    final spot = controller.spotlight;
    final avatar = spot.avatar;
    final avatarEvent = avatar == null || avatar.mxc == null
        ? null
        : avatar.toEvent(controller.room, 'spotlight#${avatar.mxc}');
    // Auf schmaler Bühne frei von Werte-Knopf (links) und den Knöpfen des
    // Hosts (rechts).
    return LayoutBuilder(
      builder: (context, box) {
        final side = box.maxWidth < kStageCompactWidth ? 56.0 : 8.0;
        return _pill(context, spot, avatarEvent, side);
      },
    );
  }

  Widget _pill(
    BuildContext context,
    Spotlight spot,
    Event? avatarEvent,
    double side,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.onInverseSurface;
    return AnimatedPadding(
      duration: Motion.of(context, Motion.medium),
      padding: EdgeInsets.fromLTRB(side, controller.gmTyping ? 48 : 8, side, 0),
      child: Align(
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          child: spot.isEmpty
              ? const SizedBox.shrink()
              : ConstrainedBox(
                  key: pillKey,
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Material(
                    color: scheme.inverseSurface.withValues(alpha: 0.85),
                    shape: StadiumBorder(
                      side: BorderSide(color: scheme.primary, width: 1.5),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: scheme.primaryContainer,
                            foregroundColor: scheme.onPrimaryContainer,
                            child: avatarEvent == null
                                ? Text(spot.who.characters.first.toUpperCase())
                                : ClipOval(
                                    child: MxcImage(
                                      key: ValueKey(avatarEvent.eventId),
                                      event: avatarEvent,
                                      isThumbnail: false,
                                      fit: BoxFit.cover,
                                      width: 32,
                                      height: 32,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  L10n.of(context).presentationSpotlightTurn(
                                    spot.who.split(',').first.trim(),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: on,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (spot.ask case final ask?
                                    when ask.isNotEmpty)
                                  Text(
                                    ask,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: on,
                                    ),
                                  ),
                              ],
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
}
