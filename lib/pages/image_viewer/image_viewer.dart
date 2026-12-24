// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer_view.dart';
import 'package:fluffychat/person_chat/share_target_sheet.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/share_scaffold_dialog.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import '../../utils/matrix_sdk_extensions/event_extension.dart';

class ImageViewer extends StatefulWidget {
  final Event event;
  final Timeline? timeline;
  final BuildContext outerContext;

  /// Messenger: feste Liste zum Durchwischen statt der Timeline eines Raums,
  /// z. B. alle Medien einer Person über alle Räume. Ohne sie bleibt alles
  /// wie bisher (Timeline bzw. nur [event]).
  final List<Event>? events;

  /// Messenger: lädt weitere Einträge für [events] nach. Bekommt die
  /// gezeigte Stelle und die Länge der Liste; liefert die neue Liste oder
  /// null, wenn (noch) nichts nachzuladen ist.
  final Future<List<Event>?> Function(int index, int length)? loadMore;

  const ImageViewer(
    this.event, {
    required this.outerContext,
    this.timeline,
    this.events,
    this.loadMore,
    super.key,
  });

  @override
  ImageViewerController createState() => ImageViewerController();
}

class ImageViewerController extends State<ImageViewer> {
  final FocusNode focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    // Messenger: eine feste Liste geht vor der Timeline.
    final events = widget.events;
    allEvents = events != null && events.isNotEmpty
        ? List.of(events)
        : widget.timeline?.events
                  .where(
                    (event) => {
                      MessageTypes.Image,
                      MessageTypes.Sticker,
                      if (PlatformInfos.supportsVideoPlayer) MessageTypes.Video,
                    }.contains(event.messageType),
                  )
                  .toList()
                  .reversed
                  .toList() ??
              [widget.event];
    var index = allEvents.indexWhere(
      (event) => event.eventId == widget.event.eventId,
    );
    if (index < 0) index = 0;
    pageController = PageController(initialPage: index);
    // Messenger: nicht während des Bauens nachladen (der Lader meldet sich
    // sofort bei seinen Zuhörern).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _maybeLoadMore(index);
    });
  }

  late final PageController pageController;

  // Messenger: nicht final, damit [ImageViewer.loadMore] die Liste verlängern
  // kann.
  late List<Event> allEvents;

  /// Messenger: Das gezeigte Bild ist vergrößert; dann wird nicht geblättert.
  bool imageZoomed = false;

  void onZoomChanged(bool zoomed) => setState(() => imageZoomed = zoomed);

  /// Messenger: beim Blättern nachladen, wenn [ImageViewer.loadMore] da ist.
  void onPageChanged(int index) {
    // Das nächste Bild beginnt immer in Originalgröße.
    setState(() => imageZoomed = false);
    _maybeLoadMore(index);
  }

  Future<void> _maybeLoadMore(int index) async {
    final loadMore = widget.loadMore;
    if (loadMore == null) return;
    final List<Event>? more;
    try {
      more = await loadMore(index, allEvents.length);
    } catch (e, s) {
      Logs().w('Bildansicht: Nachladen fehlgeschlagen', e, s);
      return;
    }
    if (more == null || more.isEmpty || !mounted) return;
    // Die gezeigte Stelle behalten, auch wenn sich die Liste davor ändert.
    final shown = pageController.hasClients ? _index : index;
    final currentId = allEvents[shown.clamp(0, allEvents.length - 1)].eventId;
    setState(() => allEvents = List.of(more!));
    final newIndex = allEvents.indexWhere((e) => e.eventId == currentId);
    if (newIndex >= 0 && newIndex != shown && pageController.hasClients) {
      pageController.jumpToPage(newIndex);
    }
  }

  void onKeyEvent(KeyEvent event) {
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        if (canGoBack) prevImage();
        break;
      case LogicalKeyboardKey.arrowRight:
        if (canGoNext) nextImage();
        break;
    }
  }

  Future<void> prevImage() async {
    await pageController.previousPage(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> nextImage() async {
    await pageController.nextPage(
      duration: FluffyThemes.animationDuration,
      curve: FluffyThemes.animationCurve,
    );
    if (!mounted) return;
    setState(() {});
  }

  int get _index => pageController.page?.toInt() ?? 0;

  Event get currentEvent => allEvents[_index];

  bool get canGoNext => _index < allEvents.length - 1;

  bool get canGoBack => _index > 0;

  /// Forward this image to another room.
  // Messenger (Teilen): Personen und Gruppen statt der einzelnen Räume.
  void forwardAction() => showShareTargetSheet(context, [
    ContentShareItem(currentEvent.content.copy()..remove('m.relates_to')),
  ]);

  /// Save this file with a system call.
  void saveFileAction(BuildContext context) => currentEvent.saveFile(context);

  /// Save this file with a system call.
  void shareFileAction(BuildContext context) => currentEvent.shareFile(context);

  static const maxScaleFactor = 1.5;

  /// Go back if user swiped it away
  void onInteractionEnds(ScaleEndDetails endDetails) {
    if (PlatformInfos.usesTouchscreen == false) {
      if (endDetails.velocity.pixelsPerSecond.dy >
          MediaQuery.sizeOf(context).height * maxScaleFactor) {
        Navigator.of(context, rootNavigator: false).pop();
      }
    }
  }

  @override
  void dispose() {
    focusNode.dispose();
    pageController.dispose();
    super.dispose();
  }

  // Messenger: eigener ScaffoldMessenger, damit Leisten der App (laufende
  // Sprachnachricht) nicht auch im Viewer stehen und das Medium abschneiden.
  // Hinweise aus der Ansicht (gespeichert, Fehler) erscheinen im Viewer.
  @override
  Widget build(BuildContext context) =>
      ScaffoldMessenger(child: ImageViewerView(this));
}
