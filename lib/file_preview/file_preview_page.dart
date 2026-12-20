import 'dart:async';
import 'dart:isolate';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/file_preview/file_kind.dart';
import 'package:fluffychat/file_preview/office_converter.dart';
import 'package:fluffychat/file_preview/open_externally.dart';
import 'package:fluffychat/file_preview/table_data.dart';
import 'package:fluffychat/file_preview/table_view.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/html_message.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:pdfrx/pdfrx.dart';

/// Messenger (Anhang-Vorschau): zeigt eine Datei aus dem Chat in der App,
/// mit Speichern, Teilen und „Mit anderer App öffnen“ oben.
///
/// Die entschlüsselte Datei bleibt im Speicher; auf die Platte kommt sie nur
/// beim Speichern und für „Mit anderer App öffnen“.
class FilePreviewPage extends StatefulWidget {
  final Event event;
  final FilePreviewKind kind;

  const FilePreviewPage(this.event, {required this.kind, super.key});

  @override
  State<FilePreviewPage> createState() => _FilePreviewPageState();
}

/// Was die Seite zeigt, wenn die Datei geladen ist.
sealed class _Content {
  const _Content();
}

class _PdfContent extends _Content {
  final Uint8List pdf;
  const _PdfContent(this.pdf);
}

class _TableContent extends _Content {
  final List<PreviewSheet> sheets;
  const _TableContent(this.sheets);
}

class _TextContent extends _Content {
  final String text;
  final bool truncated;

  /// Hinweis darüber, etwa „nur der Text“ bei Office-Dateien.
  final String? notice;
  const _TextContent(this.text, {this.truncated = false, this.notice});
}

class _MarkdownContent extends _Content {
  final String html;
  const _MarkdownContent(this.html);
}

class _NoPreview extends _Content {
  final String message;
  const _NoPreview(this.message);
}

class _FilePreviewPageState extends State<FilePreviewPage> {
  MatrixFile? _file;
  _Content? _content;
  double? _progress;
  bool _converting = false;

  String get _filename =>
      widget.event.content.tryGet<String>('filename') ?? widget.event.body;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // L10n gibt es erst hier, nicht in initState.
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final l10n = L10n.of(context);
    final event = widget.event;
    final size = event.infoMap['size'];
    try {
      final file = await event.downloadAndDecryptAttachment(
        onDownloadProgress: size is int && size > 0
            ? (bytes) {
                if (mounted) setState(() => _progress = bytes / size);
              }
            : null,
      );
      if (!mounted) return;
      setState(() => _file = file);
      final content = await _prepare(file.bytes, l10n);
      if (mounted) setState(() => _content = content);
    } catch (e, s) {
      Logs().w('Vorschau: Datei nicht geladen', e, s);
      if (!mounted) return;
      setState(() => _content = _NoPreview(e.toLocalizedString(context)));
    }
  }

  Future<_Content> _prepare(Uint8List bytes, L10n l10n) async {
    final kind = refineFilePreviewKind(widget.kind, bytes);
    final ext = fileExtensionOf(_filename);
    switch (kind) {
      case FilePreviewKind.pdf:
        return _PdfContent(bytes);
      case FilePreviewKind.delimited:
        final name = _filename;
        final sheet = await Isolate.run(
          () => parseDelimited(
            decodePreviewText(bytes),
            delimiter: ext == 'tsv' || ext == 'tab' ? '\t' : null,
            name: name,
          ),
        );
        return _TableContent([sheet]);
      case FilePreviewKind.spreadsheet:
        try {
          return _TableContent(await Isolate.run(() => readXlsx(bytes)));
        } catch (e, s) {
          Logs().w('Vorschau: xlsx nicht lesbar', e, s);
          return _office(bytes, ext, l10n);
        }
      case FilePreviewKind.markdown:
        final text = decodePreviewText(bytes);
        final html = await Isolate.run(
          () => md.markdownToHtml(
            text.length > previewMaxTextChars
                ? text.substring(0, previewMaxTextChars)
                : text,
            extensionSet: md.ExtensionSet.gitHubWeb,
          ),
        );
        return _MarkdownContent(html);
      case FilePreviewKind.text:
        return _text(decodePreviewText(bytes));
      case FilePreviewKind.office:
        return _office(bytes, ext, l10n);
      case FilePreviewKind.none:
        return _NoPreview(l10n.filePreviewNoPreview);
    }
  }

  _TextContent _text(String text, {String? notice}) =>
      text.length > previewMaxTextChars
      ? _TextContent(
          text.substring(0, previewMaxTextChars),
          truncated: true,
          notice: notice,
        )
      : _TextContent(text, notice: notice);

  /// Office: erst der Konverter (PDF), sonst nur der Text.
  Future<_Content> _office(Uint8List bytes, String ext, L10n l10n) async {
    final converter = OfficeConverter.fromSetting(
      AppSettings.officeConverterUrl.value,
    );
    var notice = l10n.filePreviewTextOnly;
    if (converter != null) {
      if (mounted) setState(() => _converting = true);
      try {
        final pdf = await converter.toPdf(
          client: widget.event.room.client,
          bytes: bytes,
          filename: _filename,
          cacheKey: widget.event.eventId,
        );
        return _PdfContent(pdf);
      } on OfficeConverterException catch (e) {
        notice = l10n.filePreviewConverterFallback(e.message(l10n));
      } finally {
        if (mounted) setState(() => _converting = false);
      }
    }
    final text = await Isolate.run(() => extractOfficeText(bytes, ext));
    if (text == null || text.trim().isEmpty) {
      return _NoPreview(converter == null ? l10n.filePreviewNoPreview : notice);
    }
    return _text(text, notice: notice);
  }

  Future<void> _openExternally() async {
    final file = _file;
    if (file == null) return;
    final l10n = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final opened = await openFileExternally(file.bytes, _filename);
    if (!opened) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.filePreviewOpenFailed)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final file = _file;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.close,
              onPressed: Navigator.of(context).pop,
            ),
            title: Text(
              _filename,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            actions: [
              if (PlatformInfos.isDesktop)
                IconButton(
                  icon: const Icon(Icons.open_in_new),
                  tooltip: l10n.filePreviewOpenWith,
                  onPressed: file == null ? null : _openExternally,
                ),
              IconButton(
                icon: Icon(Icons.adaptive.share_outlined),
                tooltip: PlatformInfos.isMobile
                    ? l10n.filePreviewOpenWith
                    : l10n.share,
                onPressed: file == null ? null : () => file.share(context),
              ),
              IconButton(
                icon: const Icon(Icons.download_outlined),
                tooltip: l10n.saveFile,
                onPressed: file == null ? null : () => file.save(context),
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: MotionSwitcher(
            child: KeyedSubtree(
              key: ValueKey(_content?.runtimeType ?? _converting),
              child: _body(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final content = _content;
    if (content == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            CircularProgressIndicator(value: _converting ? null : _progress),
            Text(
              _converting ? l10n.filePreviewConverting : l10n.loadingPleaseWait,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return switch (content) {
      _PdfContent(:final pdf) => PdfViewer.data(
        pdf,
        sourceName: widget.event.eventId,
        params: PdfViewerParams(
          backgroundColor: theme.colorScheme.surfaceContainerHighest,
          errorBannerBuilder: (context, error, stackTrace, documentRef) =>
              _Message(text: l10n.filePreviewPdfError),
        ),
      ),
      _TableContent(:final sheets) => PreviewTables(sheets: sheets),
      _TextContent(:final text, :final truncated, :final notice) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (notice != null) _Notice(text: notice),
          if (truncated) _Notice(text: l10n.filePreviewTruncatedText),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: SelectableText(
                text,
                style: TextStyle(
                  fontFamily: notice == null ? 'RobotoMono' : null,
                  fontSize: notice == null ? 13 : AppConfig.messageFontSize,
                  height: 1.4,
                ),
              ),
            ),
          ),
        ],
      ),
      _MarkdownContent(:final html) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: HtmlMessage(
              html: html,
              room: widget.event.room,
              textColor: theme.colorScheme.onSurface,
              fontSize: AppConfig.messageFontSize,
              linkStyle: TextStyle(
                color: theme.colorScheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: theme.colorScheme.primary,
              ),
              onOpen: (link) => UrlLauncher(context, link.url).launchUrl(),
            ),
          ),
        ),
      ),
      _NoPreview(:final message) => _Message(
        text: message,
        action: _file == null
            ? null
            : FilledButton.icon(
                icon: const Icon(Icons.download_outlined),
                label: Text(l10n.saveFile),
                onPressed: () => _file?.save(context),
              ),
      ),
    };
  }
}

class _Notice extends StatelessWidget {
  final String text;
  const _Notice({required this.text});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(
          text,
          style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  final String text;
  final Widget? action;
  const _Message({required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 16,
          children: [
            Icon(
              Icons.description_outlined,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}
