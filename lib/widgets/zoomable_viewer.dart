// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:material_ui/material_ui.dart';

/// Messenger: [InteractiveViewer] für Bilder, der weiß, ob gerade vergrößert
/// ist. Vergrößert gehört das Wischen dem Bild: Wer drumherum blättert, sperrt
/// das über [onZoomChanged], und [onInteractionEnd] (Schließen per Wisch)
/// kommt nur bei Originalgröße.
class ZoomableViewer extends StatefulWidget {
  final Widget child;
  final ValueChanged<bool>? onZoomChanged;
  final GestureScaleEndCallback? onInteractionEnd;

  const ZoomableViewer({
    required this.child,
    this.onZoomChanged,
    this.onInteractionEnd,
    super.key,
  });

  @override
  State<ZoomableViewer> createState() => _ZoomableViewerState();
}

class _ZoomableViewerState extends State<ZoomableViewer> {
  /// Etwas Spielraum: Wer fast ganz herausgezoomt hat, will wieder blättern.
  static const _zoomThreshold = 1.05;

  final _transformation = TransformationController();
  bool _zoomed = false;
  bool _zoomedAtStart = false;

  @override
  void initState() {
    super.initState();
    // Am Controller statt am Ende der Geste: Der Zoom läuft nach dem Loslassen
    // noch aus.
    _transformation.addListener(_onTransformation);
  }

  @override
  void dispose() {
    _transformation.dispose();
    super.dispose();
  }

  void _onTransformation() {
    final zoomed = _transformation.value.getMaxScaleOnAxis() > _zoomThreshold;
    if (zoomed == _zoomed) return;
    _zoomed = zoomed;
    widget.onZoomChanged?.call(zoomed);
  }

  @override
  Widget build(BuildContext context) => InteractiveViewer(
    transformationController: _transformation,
    minScale: 1.0,
    maxScale: 10.0,
    onInteractionStart: (_) => _zoomedAtStart = _zoomed,
    onInteractionEnd: (details) {
      if (_zoomed || _zoomedAtStart) return;
      widget.onInteractionEnd?.call(details);
    },
    child: widget.child,
  );
}
