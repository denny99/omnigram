// Messenger (Präsentation): die Karte auf der Bühne, gebaut nach dem
// Spielerfenster von D&D Studio (players.html, `show.map`): das Kartenbild
// mit runden Markern für Helden und NSC (Name darunter), den Orten als
// Pins und dem Nebel über den Feldern. Ohne `big` steht ein kleines
// Kärtchen unten rechts (frei von Werten links oben, Spotlight oben, den
// Knöpfen des Hosts rechts oben und dem Titel unten); ein Tipp macht es
// groß. Mit `big` (oder ohne Bild) füllt die Karte die Bühne. Bewegt die
// Spielleitung nur die Marker (`keep`), gleiten sie 0,8 s.
import 'dart:math';
import 'dart:ui' as ui;

import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_hud.dart';
import 'package:fluffychat/presentation/stage_palette.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

class StageMapView extends StatefulWidget {
  final PresentationController controller;

  const StageMapView({required this.controller, super.key});

  /// Wie lange ein Marker zu seinem neuen Feld gleitet.
  static const glide = Duration(milliseconds: 800);

  static const cardKey = ValueKey('stage-map-card');
  static const bigKey = ValueKey('stage-map-big');
  static const fogKey = ValueKey('stage-map-fog');

  /// Key des Markers [name] (Tests): liegt auf dem runden Bild.
  static ValueKey<String> markerKey(String name) =>
      ValueKey('stage-map-marker-$name');

  /// Key des Pins des Orts [name] (Tests).
  static ValueKey<String> placeKey(String name) =>
      ValueKey('stage-map-place-$name');

  @override
  State<StageMapView> createState() => _StageMapViewState();
}

class _StageMapViewState extends State<StageMapView> {
  /// Groß getippt, für die Szene [_tappedScene].
  bool _tapped = false;
  String? _tappedScene;

  /// Hält die Karte (Bilder, Gleiten) beim Wechsel klein ↔ groß.
  final _boardKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final scope = StageScope.of(context);
    final s = scope.shown;
    final map = s.map;
    if (map == null || map.image == null) return const SizedBox.shrink();
    if (_tappedScene != s.sceneEventId) _tapped = false;
    final hasPicture =
        s.kind == StageKind.video ||
        s.kind == StageKind.slides ||
        s.standingPicture(widget.controller.room) != null;
    final big = map.big || !hasPicture || _tapped;
    final canToggle = hasPicture && !map.big;
    final l10n = L10n.of(context);
    void toggle() => setState(() {
      _tapped = !_tapped;
      _tappedScene = s.sceneEventId;
    });

    // Eigene Ebene: die Bühne zeichnet in jedem Ken-Burns-Bild neu, die
    // Karte (mit dem unscharfen Nebel) nicht.
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          final board = _MapBoard(
            key: _boardKey,
            map: map,
            stage: s,
            controller: widget.controller,
            glide: scope.reduced || !scope.isLive
                ? Duration.zero
                : StageMapView.glide,
            big: big,
          );
          if (big) {
            return ColoredBox(
              key: StageMapView.bigKey,
              color: AppColors.of(context).mediaBackground,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 44, 12, 52),
                child: Center(
                  child: Tooltip(
                    message: canToggle ? l10n.presentationMapSmall : '',
                    child: GestureDetector(
                      onTap: canToggle ? toggle : null,
                      child: board,
                    ),
                  ),
                ),
              ),
            );
          }
          final compact = box.maxWidth < kStageCompactWidth;
          return Align(
            alignment: Alignment.bottomRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 52),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: box.maxWidth * (compact ? 0.38 : 0.33),
                  maxHeight: max(box.maxHeight * 0.6 - 52, 40),
                ),
                child: Tooltip(
                  message: l10n.presentationMapLarge,
                  child: GestureDetector(
                    key: StageMapView.cardKey,
                    onTap: toggle,
                    child: board,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Das Kartenbild mit Nebel, Orten und Markern, im Seitenverhältnis des
/// Bilds.
class _MapBoard extends StatelessWidget {
  final StageMap map;
  final StageState stage;
  final PresentationController controller;
  final Duration glide;
  final bool big;

  const _MapBoard({
    required this.map,
    required this.stage,
    required this.controller,
    required this.glide,
    required this.big,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final scope = StageScope.of(context);
    final room = controller.room;
    final image = map.image!;
    final w = image.width, h = image.height;
    final ratio = w != null && h != null && w > 0 && h > 0 ? w / h : 4 / 3;
    return AspectRatio(
      aspectRatio: ratio,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: StagePalette.brass.withValues(alpha: 0.55),
            width: 2,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            boxShadow: [
              BoxShadow(color: Colors.black.withAlpha(140), blurRadius: 24),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LayoutBuilder(
              builder: (context, box) {
                final size = box.biggest;
                final avatar = (size.width * (big ? 0.05 : 0.075)).clamp(
                  18.0,
                  40.0,
                );
                final fan = _fanOffsets(map.markers, avatar);
                return Stack(
                  clipBehavior: Clip.none,
                  fit: StackFit.expand,
                  children: [
                    scope.pictureBuilder(
                      context,
                      stage.mediaEvent(room, image, 'map'),
                    ),
                    if (map.fog.isNotEmpty)
                      IgnorePointer(
                        child: CustomPaint(
                          key: StageMapView.fogKey,
                          painter: StageFogPainter(map),
                        ),
                      ),
                    if (!map.placesOff)
                      for (final p in map.places)
                        _pin(context, p, size, big: big),
                    for (final (i, m) in map.markers.indexed)
                      _marker(context, m, size, avatar, fan[i] ?? 0),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Seitlicher Versatz (px) der Marker mit `fan`: an derselben Stelle
  /// nebeneinander, nach `fan` sortiert.
  static Map<int, double> _fanOffsets(List<MapMarker> markers, double avatar) {
    final groups = <String, List<int>>{};
    for (final (i, m) in markers.indexed) {
      if (m.fan == null) continue;
      groups.putIfAbsent('${m.x},${m.y}', () => []).add(i);
    }
    final step = _markerWidth(avatar) + 4;
    final out = <int, double>{};
    for (final g in groups.values) {
      g.sort((a, b) => markers[a].fan!.compareTo(markers[b].fan!));
      for (final (rank, i) in g.indexed) {
        out[i] = (rank - (g.length - 1) / 2) * step;
      }
    }
    return out;
  }

  static double _markerWidth(double avatar) => max(avatar * 2.4, 64);

  static const _labelHeight = 18.0;

  Widget _marker(
    BuildContext context,
    MapMarker m,
    Size size,
    double avatar,
    double fanX,
  ) {
    final width = _markerWidth(avatar);
    final height = avatar + 2 + _labelHeight;
    // Ein neuer Szenen-Schlüssel: auf einer neuen Karte gleitet nichts.
    return TweenAnimationBuilder<Offset>(
      key: ValueKey('marker-${stage.sceneEventId}-${m.name}'),
      tween: Tween(end: Offset(m.x / 100, m.y / 100)),
      duration: glide,
      curve: Curves.easeInOut,
      builder: (context, at, child) => Positioned(
        left: at.dx * size.width - width / 2 + fanX,
        // Steht er an einem Ort: über dessen Pin, sonst mittig auf dem Punkt.
        top: m.stand
            ? at.dy * size.height - height - 4
            : at.dy * size.height - avatar / 2,
        width: width,
        height: height,
        child: child!,
      ),
      child: _MarkerFace(
        marker: m,
        stage: stage,
        controller: controller,
        avatar: avatar,
      ),
    );
  }

  Widget _pin(
    BuildContext context,
    MapPlace p,
    Size size, {
    required bool big,
  }) {
    const dot = 10.0;
    const width = 120.0;
    final colors = AppColors.of(context);
    return Positioned(
      key: StageMapView.placeKey(p.name),
      left: p.x / 100 * size.width - width / 2,
      top: p.y / 100 * size.height - dot / 2 - 2,
      width: width,
      child: IgnorePointer(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: StagePalette.brass,
                border: Border.all(color: StagePalette.felt, width: 2),
                boxShadow: [
                  BoxShadow(color: Colors.black.withAlpha(140), blurRadius: 4),
                ],
              ),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: StagePalette.felt.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onMedia,
                  fontSize: big ? 12 : 10,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rundes Bild (oder Initialen) mit dem Namen darunter.
class _MarkerFace extends StatelessWidget {
  final MapMarker marker;
  final StageState stage;
  final PresentationController controller;
  final double avatar;

  const _MarkerFace({
    required this.marker,
    required this.stage,
    required this.controller,
    required this.avatar,
  });

  @override
  Widget build(BuildContext context) {
    final scope = StageScope.of(context);
    final colors = AppColors.of(context);
    final media = marker.avatar;
    final name = marker.name.split(',').first.trim();
    final initials = name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w.characters.first.toUpperCase())
        .join();
    return IgnorePointer(
      child: Column(
        children: [
          Container(
            key: StageMapView.markerKey(marker.name),
            width: avatar,
            height: avatar,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: StagePalette.felt,
              border: Border.all(
                color: marker.npc ? StagePalette.moss : StagePalette.brass,
                width: 2,
              ),
              boxShadow: [
                BoxShadow(color: Colors.black.withAlpha(150), blurRadius: 8),
              ],
            ),
            child: ClipOval(
              child: media != null
                  ? scope.pictureBuilder(
                      context,
                      stage.mediaEvent(
                        controller.room,
                        media,
                        'marker-${marker.name}',
                      ),
                    )
                  : Center(
                      child: Text(
                        initials,
                        style: TextStyle(
                          color: colors.onMedia,
                          fontWeight: FontWeight.w600,
                          fontSize: avatar * 0.38,
                        ),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 2),
          SizedBox(
            height: _MapBoard._labelHeight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: StagePalette.felt.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onMedia,
                  fontSize: 11,
                  fontWeight: marker.npc ? FontWeight.w400 : FontWeight.w600,
                  fontStyle: marker.npc ? FontStyle.italic : FontStyle.normal,
                  height: 1.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Der Nebel über der Karte: die Felder mit `0` dunkel, mit `1` frei, die
/// Kanten weich (wie im Studio ein Bild mit einem Pixel je Feld, gestreckt).
class StageFogPainter extends CustomPainter {
  final StageMap map;

  StageFogPainter(this.map);

  @override
  void paint(Canvas canvas, Size size) {
    final rows = map.fog.length;
    final cols = map.fog.fold(0, (n, r) => max(n, r.length));
    if (rows == 0 || cols == 0 || size.isEmpty) return;
    final cw = size.width / cols, ch = size.height / rows;
    final bounds = Offset.zero & size;
    canvas.save();
    canvas.clipRect(bounds);
    canvas.saveLayer(
      bounds,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: cw * 0.45,
          sigmaY: ch * 0.45,
        ),
    );
    final paint = Paint()..color = StagePalette.mapFog;
    for (var r = 0; r < rows; r++) {
      var c = 0;
      while (c < cols) {
        if (map.revealed(r, c)) {
          c++;
          continue;
        }
        final start = c;
        while (c < cols && !map.revealed(r, c)) {
          c++;
        }
        // Am Rand über die Karte hinaus, damit die Unschärfe dort nicht
        // aufhellt.
        final left = start == 0 ? -cw : start * cw;
        final right = c == cols ? size.width + cw : c * cw;
        final top = r == 0 ? -ch : r * ch;
        final bottom = r == rows - 1 ? size.height + ch : (r + 1) * ch;
        canvas.drawRect(Rect.fromLTRB(left, top, right, bottom), paint);
      }
    }
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(StageFogPainter old) => !listEquals(old.map.fog, map.fog);
}
