// Messenger (Antwortvorschläge): Bietet die Gegenseite Antworten an (Block
// `com.deltastone.suggestions`, Spezifikation §9), stehen die offenen
// Einträge für mich als Chips über der Eingabe. Ein Tipp schickt den Text der
// Option mit der Markierung `com.deltastone.suggestion_reply`; die eigenen
// Worte bleiben in der Eingabe immer möglich.

import 'dart:math';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/person_chat/composer_actions.dart';
import 'package:fluffychat/presentation/foreign_table.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/suggestions/suggestions.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Schickt die Antwort; Standard: `room.sendEvent(content)`.
typedef SuggestionSend =
    Future<void> Function(Room room, Map<String, Object?> content);

Future<void> sendSuggestionReply(Room room, Map<String, Object?> content) =>
    room.sendEvent(content);

/// Wem Vorschläge in [room] geglaubt werden: im Präsentationsraum nur der
/// Spielleitung, sonst jedem außer mir.
bool Function(String) suggestionTrust(Room room) {
  final marker = PresentationMarker.of(room);
  if (marker != null) return marker.trusts;
  final me = room.client.userID;
  return (sender) => sender != me;
}

class SuggestionChips extends StatefulWidget {
  /// Der Raum der Eingabe, null = nichts zeigen (etwa bei Mail).
  final Room? room;

  /// Die Events des Raums, neueste zuerst, ungefiltert (eigenständige
  /// Vorschläge sind im Verlauf versteckt).
  final Iterable<Event> events;
  final SuggestionSend onSend;

  const SuggestionChips({
    required this.room,
    required this.events,
    this.onSend = sendSuggestionReply,
    super.key,
  });

  @override
  State<SuggestionChips> createState() => _SuggestionChipsState();
}

class _SuggestionChipsState extends State<SuggestionChips> {
  /// Nach einem Tipp sofort weg (bis das Echo im Verlauf steht).
  final _sent = <String>{};

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final me = room?.client.userID;
    // Kann im Kanal nichts rausgehen, auch keine Vorschläge.
    final blocked =
        room == null ||
        me == null ||
        composerBlockedReason(context, room) != null;
    final found = blocked
        ? null
        : openSuggestions(
                widget.events,
                myUserId: me,
                trusted: suggestionTrust(room),
              ) ??
              _foreignOffer(room);
    final open = found?.open
        .where((o) => !_sent.contains('${found.offer.id}/${o.index}'))
        .toList();
    return MotionReveal(
      alignment: Alignment.bottomCenter,
      child: found == null || open == null || open.isEmpty
          ? null
          : _chips(context, room!, found.offer, open),
    );
  }

  Widget _chips(
    BuildContext context,
    Room room,
    SuggestionOffer offer,
    List<OpenSuggestion> open,
  ) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    return Padding(
      key: const Key('suggestion_chips'),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
      child: Center(
        child: ConstrainedBox(
          // Höchstens etwa 15 % der Höhe; mehr Fragen scrollen.
          constraints: BoxConstraints(
            maxWidth: FluffyThemes.maxTimelineWidth,
            maxHeight: max(72, MediaQuery.sizeOf(context).height * 0.15),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in open)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (o.entry.ask.isNotEmpty || o.entry.label.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 2),
                            child: Text(
                              o.entry.ask.isNotEmpty
                                  ? o.entry.ask
                                  : o.entry.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        // Eine Zeile, die waagerecht scrollt, statt einer
                        // Zeile je langer Option.
                        _OptionRow(
                          children: [
                            for (var i = 0; i < o.entry.options.length; i++)
                              Semantics(
                                button: true,
                                label: l10n.suggestionSendAnswer(
                                  o.entry.options[i],
                                ),
                                excludeSemantics: true,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.sizeOf(context).width * 0.75,
                                  ),
                                  child: ActionChip(
                                    label: Text(
                                      o.entry.options[i],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    tooltip: l10n.suggestionSendAnswer(
                                      o.entry.options[i],
                                    ),
                                    backgroundColor:
                                        theme.colorScheme.secondaryContainer,
                                    labelStyle: TextStyle(
                                      color: theme
                                          .colorScheme
                                          .onSecondaryContainer,
                                    ),
                                    side: BorderSide.none,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppConfig.borderRadius,
                                      ),
                                    ),
                                    onPressed: () =>
                                        _tap(room, offer, o.index, i),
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
          ),
        ),
      ),
    );
  }

  /// Messenger (Präsentation in fremden Gruppen): das offene Angebot der
  /// Spielleitung aus einer schlichten Nachricht (siehe [ForeignTable]).
  ({SuggestionOffer offer, List<OpenSuggestion> open})? _foreignOffer(
    Room room,
  ) {
    final found = ForeignTable.openOffer(widget.events);
    if (found == null) return null;
    if (!ForeignTable.isTable(room, widget.events.toList())) return null;
    final entry = SuggestionEntry(
      ask: found.offer.question,
      options: found.offer.options,
    );
    return (
      offer: SuggestionOffer(found.event.eventId, [entry], found.event),
      open: [(index: 0, entry: entry)],
    );
  }

  /// Ein Angebot aus einer schlichten Nachricht (ohne Block).
  static bool _isForeign(SuggestionOffer offer) =>
      SuggestionOffer.ofEvent(offer.event) == null;

  void _tap(Room room, SuggestionOffer offer, int entry, int option) {
    setState(() => _sent.add('${offer.id}/$entry'));
    widget
        .onSend(
          room,
          // Am fremden Spieltisch geht die Zahl als schlichter Text raus;
          // die Bridge ordnet sie der Option zu.
          _isForeign(offer)
              ? {'msgtype': MessageTypes.Text, 'body': '${option + 1}'}
              : suggestionReplyContent(offer, entry, option),
        )
        .catchError(
          (Object e, StackTrace s) =>
              Logs().w('Antwortvorschlag nicht gesendet', e, s),
        );
  }
}

/// Die Optionen einer Frage in einer Zeile, die waagerecht scrollt; steht
/// rechts noch mehr, blendet der Rand weich aus.
class _OptionRow extends StatefulWidget {
  final List<Widget> children;

  const _OptionRow({required this.children});

  @override
  State<_OptionRow> createState() => _OptionRowState();
}

class _OptionRowState extends State<_OptionRow> {
  /// Im State gehalten, damit die Position jeden Neubau übersteht.
  final _controller = ScrollController();
  bool _more = false;

  bool _update(ScrollMetrics m) {
    final more = m.extentAfter > 1;
    if (more != _more) setState(() => _more = more);
    return false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Die ShaderMask bleibt immer im Baum, nur ihr Verlauf wechselt: ein
    // Wechsel der Baumstruktur beim Scrollen (Maske an/aus) baut die
    // ScrollView neu, und die Zeile springt zurück an den Anfang.
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) => LinearGradient(
        colors: [
          Colors.black.withAlpha(255),
          _more ? Colors.transparent : Colors.black.withAlpha(255),
        ],
        stops: const [0.85, 1],
      ).createShader(rect),
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _update(n.metrics),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => _update(n.metrics),
          child: SingleChildScrollView(
            key: const Key('suggestion_row'),
            controller: _controller,
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < widget.children.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  widget.children[i],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
