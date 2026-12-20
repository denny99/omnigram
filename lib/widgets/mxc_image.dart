// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/utils/client_download_content_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

class MxcImage extends StatefulWidget {
  final Uri? uri;
  final Event? event;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final bool isThumbnail;
  final bool animated;
  final Duration retryDuration;
  final Duration animationDuration;
  final Curve animationCurve;
  final ThumbnailMethod thumbnailMethod;
  final Widget Function(BuildContext context)? placeholder;
  final String? cacheKey;
  final String? cacheName;
  final Client? client;
  final BorderRadius borderRadius;

  static void clearCache(String cacheName) =>
      _MxcImageState._imageDataCaches.remove(cacheName);

  /// Messenger (Präsentation): legt [data] vorab unter [cacheKey] in den
  /// Cache [cacheName] (die Bühne lädt ein Bild vor seinem Übergang); es
  /// bleiben die [keep] zuletzt gelegten Einträge.
  static void putCache(
    String cacheName,
    String cacheKey,
    Uint8List data, {
    int keep = 4,
  }) {
    final cache = _MxcImageState._imageDataCaches[cacheName] ??= {};
    cache.remove(cacheKey);
    cache[cacheKey] = data;
    while (cache.length > keep) {
      cache.remove(cache.keys.first);
    }
  }

  /// Messenger (Präsentation): die Bytes unter [cacheKey] im Cache
  /// [cacheName], oder null.
  static Uint8List? cachedData(String cacheName, String cacheKey) =>
      _MxcImageState._imageDataCaches[cacheName]?[cacheKey];

  const MxcImage({
    this.uri,
    this.event,
    this.width,
    this.height,
    this.fit,
    this.placeholder,
    this.isThumbnail = true,
    this.animated = false,
    this.animationDuration = FluffyThemes.animationDuration,
    this.retryDuration = const Duration(seconds: 2),
    this.animationCurve = FluffyThemes.animationCurve,
    this.thumbnailMethod = ThumbnailMethod.scale,
    this.cacheKey,
    this.client,
    this.borderRadius = BorderRadius.zero,
    this.cacheName,
    super.key,
  });

  @override
  State<MxcImage> createState() => _MxcImageState();
}

class _MxcImageState extends State<MxcImage> {
  static final Map<String?, Map<String, Uint8List>> _imageDataCaches = {};
  Map<String, Uint8List> get _imageDataCache =>
      _imageDataCaches[widget.cacheName ?? ''] ??= {};

  Uint8List? _imageDataNoCache;

  Uint8List? get _imageData => widget.cacheKey == null
      ? _imageDataNoCache
      : _imageDataCache[widget.cacheKey];

  set _imageData(Uint8List? data) {
    if (data == null) return;
    final cacheKey = widget.cacheKey;
    cacheKey == null
        ? _imageDataNoCache = data
        : _imageDataCache[cacheKey] = data;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final client =
        widget.client ?? widget.event?.room.client ?? Matrix.of(context).client;
    if (!client.isLogged()) return;

    final uri = widget.uri;
    final event = widget.event;

    if (uri != null && uri.scheme == 'mxc') {
      final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
      final width = widget.width;
      final realWidth = width == null ? null : width * devicePixelRatio;
      final height = widget.height;
      final realHeight = height == null ? null : height * devicePixelRatio;

      final remoteData = await client.downloadMxcCached(
        uri,
        width: realWidth,
        height: realHeight,
        thumbnailMethod: widget.thumbnailMethod,
        isThumbnail: widget.isThumbnail,
        animated: widget.animated,
      );
      // Inzwischen zeigt das Widget ein anderes Bild.
      if (!mounted || widget.uri != uri) return;
      setState(() {
        _imageData = remoteData;
      });
    }

    if (event != null) {
      final useThumbnail = widget.isThumbnail && event.hasThumbnail;
      if (!useThumbnail &&
          !{
            MessageTypes.Image,
            MessageTypes.Sticker,
          }.contains(event.messageType)) {
        Logs().e('Event of type ${event.messageType} has no thumbnail!');
      }
      final source = await _downloadableEvent(event);
      final data = await source.downloadAndDecryptAttachment(
        getThumbnail: useThumbnail,
      );
      if (data.detectFileType is MatrixImageFile) {
        if (!mounted ||
            widget.event?.attachmentMxcUrl != event.attachmentMxcUrl) {
          return;
        }
        setState(() {
          _imageData = data.bytes;
        });
        return;
      }
    }
  }

  /// Messenger: Solange [event] unterwegs ist, sucht das SDK die Datei nur im
  /// lokalen Zwischenspeicher. Ein Sticker aus einem Paket und ein
  /// weitergeleitetes Bild wurden nie hochgeladen, sie liegen schon auf dem
  /// Server: Beim Sticker (ohne Dateinamen) warf das SDK, beim Bild brach es
  /// das Senden in der Anzeige ab. Solche Ereignisse lädt es als gesendete.
  Future<Event> _downloadableEvent(Event event) async {
    final transactionId = event.transactionId;
    if (event.status.isSent ||
        transactionId == null ||
        event.attachmentMxcUrl == null) {
      return event;
    }
    final localFile = await event.room.client.database.getFile(
      Uri(scheme: 'cache', host: 'file', path: transactionId),
    );
    if (localFile != null) return event;
    return Event.fromJson({
      ...event.toJson(),
      'status': EventStatus.sent.intValue,
    }, event.room);
  }

  Future<void> _tryLoad() async {
    if (_imageData != null) {
      return;
    }
    try {
      await _load();
    } on IOException catch (_) {
      if (!mounted) return;
      await Future.delayed(widget.retryDuration);
      _tryLoad();
    } on MatrixException catch (e) {
      Logs().d('Unable to load image', e);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryLoad());
  }

  /// Messenger: Nach dem Senden wechselt der [MxcImage.cacheKey] von der
  /// Transaktion zur Event-ID, das Bild bleibt dasselbe. Ohne das hier stand
  /// danach nur noch der Kreisel da, bis man den Chat neu öffnete.
  @override
  void didUpdateWidget(MxcImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameImage =
        widget.uri == oldWidget.uri &&
        widget.event?.attachmentMxcUrl == oldWidget.event?.attachmentMxcUrl;
    if (sameImage &&
        widget.cacheKey == oldWidget.cacheKey &&
        widget.cacheName == oldWidget.cacheName) {
      return;
    }
    final oldKey = oldWidget.cacheKey;
    final oldData = oldKey == null
        ? _imageDataNoCache
        : _imageDataCaches[oldWidget.cacheName ?? '']?[oldKey];
    if (!sameImage) _imageDataNoCache = null;
    if (_imageData != null) return;
    if (sameImage && oldData != null) {
      _imageData = oldData;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryLoad());
  }

  @override
  Widget build(BuildContext context) {
    final data = _imageData;
    final hasData = data != null && data.isNotEmpty;
    final ungzippedLottieData = data == null ? null : _ungzipLottie(data);

    Widget errorFallback(
      BuildContext context,
      Object error,
      StackTrace? stackTrace,
    ) {
      Logs().d('Unable to render mxc image', error, stackTrace);
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainer,
          child: Icon(
            Icons.broken_image_outlined,
            size: min(widget.height ?? 64, 64),
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      );
    }

    final imageChild = data == null
        ? _MxcImagePlaceholder(
            width: widget.width,
            height: widget.height,
            placeholder: widget.placeholder,
          )
        : (ungzippedLottieData != null
              ? Lottie.memory(
                  ungzippedLottieData,
                  width: widget.width,
                  height: widget.height,
                  fit: widget.fit,
                  errorBuilder: errorFallback,
                )
              : Image.memory(
                  data,
                  width: widget.width,
                  height: widget.height,
                  fit: widget.fit,
                  filterQuality: widget.isThumbnail
                      ? FilterQuality.low
                      : FilterQuality.medium,
                  // Messenger: blendet ein, sobald das Bild entschlüsselt
                  // ist; aus dem Zwischenspeicher steht es sofort da.
                  frameBuilder: motionImageFrame,
                  errorBuilder: errorFallback,
                ));

    // Messenger: Dauer und Kurve aus dem Widget (waren ungenutzt), bei
    // „Bewegung reduzieren“ sofort.
    return AnimatedCrossFade(
      duration: Motion.of(context, widget.animationDuration),
      firstCurve: widget.animationCurve,
      secondCurve: widget.animationCurve,
      sizeCurve: widget.animationCurve,
      firstChild: ClipRRect(
        borderRadius: widget.borderRadius,
        child: imageChild,
      ),
      secondChild: _MxcImagePlaceholder(
        width: widget.width,
        height: widget.height,
        placeholder: widget.placeholder,
      ),
      crossFadeState: hasData
          ? CrossFadeState.showFirst
          : CrossFadeState.showSecond,
    );
  }
}

class _MxcImagePlaceholder extends StatelessWidget {
  final double? width;
  final double? height;
  final Widget Function(BuildContext context)? placeholder;

  const _MxcImagePlaceholder({
    required this.width,
    required this.height,
    required this.placeholder,
  });

  @override
  Widget build(BuildContext context) {
    return placeholder?.call(context) ??
        Container(
          width: width,
          height: height,
          alignment: Alignment.center,
          child: const CircularProgressIndicator.adaptive(strokeWidth: 2),
        );
  }
}

Uint8List? _ungzipLottie(Uint8List data) {
  // early return if the data is not gzipped
  if (data.length < 2 || data.first != 0x1f || data[1] != 0x8b) {
    return null;
  }

  // try decoding json
  try {
    final decompressed = GZipDecoder().decodeBytes(data);
    final jsonStr = utf8.decode(decompressed);
    final json = jsonDecode(jsonStr);
    if (json is Map && json.containsKey('v')) {
      return Uint8List.fromList(utf8.encode(jsonStr));
    }
  } catch (_) {
    return null;
  }

  return null;
}
