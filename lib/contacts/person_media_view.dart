import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/file_preview/open_file.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/audio_player.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/utils/date_time_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/event_extension.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'contact_index.dart';
import 'contact_widgets.dart';
import 'person_media.dart';

/// Bereich „Medien und Dateien“ in der Kontaktkarte: die neuesten Fotos und
/// Videos als Streifen, darunter der Weg zur ganzen Sammlung. Lädt erst, wenn
/// die Karte offen ist, und bricht beim Schließen ab.
class PersonMediaSection extends StatefulWidget {
  final ContactPerson person;

  const PersonMediaSection(this.person, {super.key});

  @override
  State<PersonMediaSection> createState() => _PersonMediaSectionState();
}

class _PersonMediaSectionState extends State<PersonMediaSection> {
  static const _previewCount = 8;
  late PersonMediaLoader _loader;

  /// Solange die Medienseite offen ist, benutzt sie [_loader]; ein Neustart
  /// wartet bis danach.
  bool _pageOpen = false;
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _loader = PersonMediaLoader(widget.person.chats);
    _loader.loadMore(count: _previewCount, visual: true);
  }

  @override
  void didUpdateWidget(PersonMediaSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Die Karte baut bei jeder Änderung des Index neu; neu laden nur, wenn
    // sich die Chats der Person geändert haben (z. B. nach Zusammenführen).
    final rooms = {for (final c in widget.person.chats) c.room.id};
    if (!setEquals(rooms, _loader.roomIds)) _restart();
  }

  void _restart() {
    if (_pageOpen) {
      _stale = true;
      return;
    }
    _stale = false;
    _loader.dispose();
    _start();
  }

  @override
  void dispose() {
    _loader.dispose();
    super.dispose();
  }

  Future<void> _openAll() async {
    _pageOpen = true;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PersonMediaPage(person: widget.person, loader: _loader),
      ),
    );
    _pageOpen = false;
    if (_stale && mounted) setState(_restart);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _loader,
      builder: (context, _) {
        final visuals = _loader.visuals.take(_previewCount).toList();
        final files = _loader.files;
        final loading = _loader.isLoading;
        final nothing = visuals.isEmpty && files.isEmpty && _loader.endReached;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Die Vorschaubilder klappen auf, sobald die ersten gefunden
            // sind; Kreisel, Symbol und Texte wechseln weich.
            MotionReveal(
              child: visuals.isEmpty
                  ? null
                  : SizedBox(
                      height: 88,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: visuals.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (context, i) => SizedBox.square(
                          dimension: 88,
                          child: SharedMediaTile(visuals[i], loader: _loader),
                        ),
                      ),
                    ),
            ),
            ListTile(
              leading: CircleAvatar(
                radius: 16,
                backgroundColor: theme.colorScheme.secondaryContainer,
                foregroundColor: theme.colorScheme.onSecondaryContainer,
                child: MotionSwitcher(
                  child: loading && visuals.isEmpty
                      ? const SizedBox.square(
                          key: ValueKey('loading'),
                          dimension: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.perm_media_outlined,
                          key: ValueKey('media'),
                          size: 18,
                        ),
                ),
              ),
              title: MotionSwitcher(
                scale: 1,
                alignment: Alignment.centerLeft,
                child: Text(
                  key: ValueKey(nothing),
                  nothing
                      ? L10n.of(context).personMediaNothingShared
                      : L10n.of(context).personMediaAll,
                ),
              ),
              subtitle: MotionSwitcher(
                scale: 1,
                alignment: Alignment.centerLeft,
                child: Text(
                  key: ValueKey(loading && visuals.isEmpty),
                  loading && visuals.isEmpty
                      ? L10n.of(context).personMediaSearching
                      : L10n.of(context).personMediaAllHint,
                ),
              ),
              trailing: const Icon(Icons.chevron_right_outlined),
              onTap: _openAll,
            ),
          ],
        );
      },
    );
  }
}

/// Alle Medien und Dateien einer Person: Fotos/Videos als Raster, Dateien
/// und Sprachnachrichten als Liste; lädt beim Scrollen nach. Benutzt den
/// Lader der Kontaktkarte weiter, damit nichts doppelt geladen wird.
class PersonMediaPage extends StatelessWidget {
  final ContactPerson person;
  final PersonMediaLoader loader;

  const PersonMediaPage({
    required this.person,
    required this.loader,
    super.key,
  });

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Scaffold(
      appBar: AppBar(
        title: Text(person.name),
        bottom: TabBar(
          tabs: [
            Tab(text: L10n.of(context).personMediaTabVisual),
            Tab(text: L10n.of(context).files),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          _MediaTab(loader: loader, visual: true),
          _MediaTab(loader: loader, visual: false),
        ],
      ),
    ),
  );
}

/// Ein Tab der Medienseite; lädt beim ersten Zeigen und wenn das Ende der
/// Liste in Sicht kommt.
class _MediaTab extends StatefulWidget {
  final PersonMediaLoader loader;
  final bool visual;

  const _MediaTab({required this.loader, required this.visual});

  @override
  State<_MediaTab> createState() => _MediaTabState();
}

class _MediaTabState extends State<_MediaTab>
    with AutomaticKeepAliveClientMixin {
  /// Ob der letzte Lauf etwas gefunden hat; ohne Fund wird nicht von selbst
  /// weitergesucht, sondern erst auf Tippen (schont lange Verläufe ohne
  /// Medien).
  bool _lastFound = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    final loader = widget.loader;
    if (loader.isLoading || loader.endReached) return;
    final added = await loader.loadMore(visual: widget.visual);
    if (mounted) setState(() => _lastFound = added > 0);
  }

  bool _onScroll(ScrollNotification n) {
    if (_lastFound && n.metrics.extentAfter < 600) _more();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: widget.loader,
      builder: (context, _) {
        final loader = widget.loader;
        final items = widget.visual ? loader.visuals : loader.files;
        final footer = _Footer(
          isLoading: loader.isLoading,
          endReached: loader.endReached,
          searchedUntil: loader.searchedUntil,
          empty: items.isEmpty,
          emptyText: widget.visual
              ? L10n.of(context).personMediaNoVisuals
              : L10n.of(context).personMediaNoFiles,
          onMore: _more,
        );
        return NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: CustomScrollView(
            slivers: [
              if (widget.visual)
                SliverPadding(
                  padding: const EdgeInsets.all(4),
                  sliver: SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 140,
                          mainAxisSpacing: 4,
                          crossAxisSpacing: 4,
                        ),
                    itemCount: items.length,
                    itemBuilder: (context, i) =>
                        SharedMediaTile(items[i], loader: loader),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: items.length,
                  itemBuilder: (context, i) => SharedFileTile(items[i]),
                ),
              SliverToBoxAdapter(child: footer),
            ],
          ),
        );
      },
    );
  }
}

class _Footer extends StatelessWidget {
  final bool isLoading, endReached, empty;
  final DateTime? searchedUntil;
  final String emptyText;
  final VoidCallback onMore;

  const _Footer({
    required this.isLoading,
    required this.endReached,
    required this.searchedUntil,
    required this.empty,
    required this.emptyText,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final until = searchedUntil;
    final untilText = until == null
        ? null
        : l10n.personMediaSearchedUntil(
            DateFormat.yMMMd(
              Localizations.localeOf(context).languageCode,
            ).format(until),
          );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Kreisel, „mehr suchen“ und „alles durchsucht“ blenden über.
          MotionSwitcher(
            scale: 0.9,
            child: isLoading
                ? const CircularProgressIndicator.adaptive(
                    key: ValueKey('loading'),
                  )
                : endReached
                ? Text(
                    key: const ValueKey('end'),
                    empty ? emptyText : l10n.personMediaAllSearched,
                    style: theme.textTheme.bodySmall,
                  )
                : TextButton.icon(
                    key: const ValueKey('more'),
                    onPressed: onMore,
                    icon: const Icon(Icons.manage_search_outlined),
                    label: Text(l10n.personMediaSearchMore),
                  ),
          ),
          if (untilText != null && !endReached) ...[
            const SizedBox(height: 4),
            Text(untilText, style: theme.textTheme.labelSmall),
          ],
        ],
      ),
    );
  }
}

/// Vorschau eines Fotos oder Videos; Tippen öffnet die Vollansicht der App
/// (Videos, wo es keinen Player gibt: speichern). Mit [loader] wischt die
/// Vollansicht durch die ganze Sammlung der Person (Reihenfolge des Rasters)
/// und lädt am Ende nach.
class SharedMediaTile extends StatelessWidget {
  final SharedMedia media;
  final PersonMediaLoader? loader;

  const SharedMediaTile(this.media, {this.loader, super.key});

  void _open(BuildContext context) {
    final event = media.event;
    final videos = PlatformInfos.supportsVideoPlayer;
    if (media.kind == SharedMediaKind.video && !videos) {
      event.saveFile(context);
      return;
    }
    final loader = this.loader;
    final gallery = loader == null
        ? null
        : MediaGallery.ofLoader(loader, videos: videos);
    showDialog(
      context: context,
      builder: (_) => ImageViewer(
        event,
        outerContext: context,
        events: gallery?.events,
        loadMore: gallery?.maybeLoadMore,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final event = media.event;
    final theme = Theme.of(context);
    final radius = BorderRadius.circular(AppConfig.borderRadius / 2);
    final isVideo = media.kind == SharedMediaKind.video;
    return Material(
      clipBehavior: Clip.hardEdge,
      borderRadius: radius,
      color: isVideo
          ? theme.appColors.mediaBackground
          : theme.colorScheme.surfaceContainerHigh,
      child: InkWell(
        onTap: () => _open(context),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!isVideo || event.hasThumbnail)
              MxcImage(
                event: event,
                cacheKey: event.eventId,
                cacheName: event.room.id,
                width: 140,
                height: 140,
                fit: BoxFit.cover,
                isThumbnail: true,
              ),
            if (isVideo)
              const Center(
                child: CircleAvatar(
                  radius: 16,
                  child: Icon(Icons.play_arrow_outlined, size: 20),
                ),
              ),
            if (media.network != ChatNetwork.matrix)
              Positioned(
                left: 4,
                bottom: 4,
                child: NetworkBadge(media.network, size: 14),
              ),
          ],
        ),
      ),
    );
  }
}

/// Ob [AudioPlayerWidget] hier abspielen kann (wie im Chat).
bool get _canPlayAudio =>
    PlatformInfos.isMobile ||
    PlatformInfos.isMacOS ||
    PlatformInfos.isWeb ||
    PlatformInfos.isLinux;

/// Eine Datei oder Sprachnachricht: Name, Größe, Netz und Datum; Tippen
/// öffnet bzw. speichert sie. Audio (auch Sprachnachrichten) spielt gleich
/// hier mit dem Player aus dem Chat; Speichern dann per langem Tippen.
class SharedFileTile extends StatelessWidget {
  final SharedMedia media;

  const SharedFileTile(this.media, {super.key});

  IconData get _icon {
    final event = media.event;
    if (media.kind == SharedMediaKind.audio) {
      return event.content.containsKey('org.matrix.msc3245.voice')
          ? Icons.mic_none_outlined
          : Icons.audiotrack_outlined;
    }
    final name = _rawFileName(event).toLowerCase();
    if (name.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    return Icons.insert_drive_file_outlined;
  }

  @override
  Widget build(BuildContext context) {
    final event = media.event;
    final theme = Theme.of(context);
    final details = [
      ?event.sizeString,
      event.originServerTs.localizedTime(context),
    ].join(' · ');
    final playable = media.kind == SharedMediaKind.audio && _canPlayAudio;
    final tile = ListTile(
      leading: CircleAvatar(
        radius: 20,
        backgroundColor: theme.colorScheme.secondaryContainer,
        foregroundColor: theme.colorScheme.onSecondaryContainer,
        child: Icon(_icon, size: 20),
      ),
      title: Text(
        sharedFileName(L10n.of(context), event),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: NetworkLogo(media.network, size: 20),
      // Messenger (Anhang-Vorschau): Tipp öffnet, langes Drücken speichert.
      onTap: playable ? null : () => event.openFile(context),
      onLongPress: () => event.saveFile(context),
    );
    if (!playable) return tile;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tile,
        Padding(
          // Unter dem Text, rechts neben dem Symbol.
          padding: const EdgeInsets.only(left: 60, right: 8, bottom: 4),
          child: AudioPlayerWidget(
            event,
            key: ValueKey(event.eventId),
            color: theme.colorScheme.onSurface,
            linkColor: theme.colorScheme.primary,
            fontSize: theme.textTheme.bodyMedium?.fontSize ?? 14,
          ),
        ),
      ],
    );
  }
}

/// Dateiname, sonst der Text der Nachricht, sonst leer.
String _rawFileName(Event event) =>
    (event.content.tryGet<String>('filename') ??
            event.content.tryGet<String>('body') ??
            '')
        .trim();

/// Anzeigename einer Datei: Dateiname, sonst der Text der Nachricht, sonst
/// „Sprachnachricht“ bzw. „Datei“.
String sharedFileName(L10n l10n, Event event) {
  final name = _rawFileName(event);
  if (name.isNotEmpty) return name;
  return event.messageType == MessageTypes.Audio
      ? l10n.voiceMessage
      : l10n.personMediaFile;
}
