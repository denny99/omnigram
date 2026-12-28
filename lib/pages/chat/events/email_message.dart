import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/linux_web_window.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat/events/email_forward_chain.dart';
import 'package:fluffychat/utils/plain_text_body.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/motion.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Messenger: Mails aus der Mail-Bridge (matrimail) bringen ihr HTML im
/// formatted_body mit, Newsletter und große Mails als Datei
/// `original-email.html(.gz)`. Der HTML-Renderer des Chats kann Mail-Layouts
/// (Tabellen, Inline-Styles) nicht darstellen. Deshalb im Chat eine Karte mit
/// dem Text als Vorschau und „E-Mail ansehen“, das die Mail in einer
/// eingebetteten Webansicht zeigt: ohne JavaScript, Bilder aus dem Netz erst
/// auf Wunsch (Zählpixel), Links im Browser. Unter Linux gibt es keine
/// eingebettete Webansicht; dort öffnet sich die Mail in einem eigenen Fenster
/// (linux_web_window.dart).

const _htmlFileNames = {'original-email.html', 'original-email.html.gz'};

/// Ob [event] eine Mail mit eigenem HTML-Layout ist (nicht eine kurze Antwort,
/// die man selbst im Chat geschrieben hat).
bool isEmailHtmlMessage(Event event) {
  if (!isEmailRoom(event.room)) return false;
  if (!event.isRichMessage) return _looksLikeHtmlDocument(event.body);
  final html = event.formattedText;
  return html.length > 1500 ||
      html.contains('<table') ||
      html.contains('<style');
}

/// Betreff einer Mail: die Bridge legt ihn in jede Nachricht
/// (`com.deltastone.email.subject`), seit ein Chat je Kontakt statt je
/// Verlauf entsteht. Ältere Mails liegen in Räumen je Verlauf, deren Name der
/// Betreff ist.
String emailSubject(Event event) {
  final subject = event.content.tryGet<String>(emailSubjectField)?.trim();
  if (subject != null && subject.isNotEmpty) return subject;
  return event.room.getLocalizedDisplayname();
}

const emailSubjectField = 'com.deltastone.email.subject';

/// Manche Mails (nur HTML, quoted-printable) kommen als rohes HTML im body an.
bool _looksLikeHtmlDocument(String body) {
  final start = body.trimLeft().toLowerCase();
  return start.startsWith('<!doctype html') || start.startsWith('<html');
}

final _qpSoftBreak = RegExp(r'=\r?\n');
final _qpByte = RegExp(r'=([0-9A-Fa-f]{2})');

/// Dekodiert quoted-printable, wenn [text] danach aussieht (`=3D`, `=` am
/// Zeilenende); sonst bleibt er, wie er ist.
String decodeQuotedPrintableIfNeeded(String text) {
  if (!text.contains('=3D') && !_qpSoftBreak.hasMatch(text)) return text;
  final joined = text.replaceAll(_qpSoftBreak, '');
  final bytes = <int>[];
  var i = 0;
  for (final m in _qpByte.allMatches(joined)) {
    bytes.addAll(utf8.encode(joined.substring(i, m.start)));
    bytes.add(int.parse(m.group(1)!, radix: 16));
    i = m.end;
  }
  bytes.addAll(utf8.encode(joined.substring(i)));
  return utf8.decode(bytes, allowMalformed: true);
}

/// Der Text einer HTML-Mail ohne Layout: ohne head, style, script und
/// Kommentare ([removeHtmlDocumentParts], wie in allen Textfassungen der App),
/// Leerraum zusammengezogen, höchstens [max] Zeichen (an einer Wortgrenze
/// gekürzt). Steht der Betreff [subject] am Anfang, fällt er weg, er steht
/// schon darüber.
@visibleForTesting
String emailPreviewText(String html, {String? subject, int max = 350}) {
  final doc = html_parser.parse(decodeQuotedPrintableIfNeeded(html));
  removeHtmlDocumentParts(doc);
  // Zeilenumbrüche und Zellen trennen Wörter; sonst kleben sie aneinander.
  for (final el in doc.querySelectorAll('br, p, div, td, tr, li, h1, h2, h3')) {
    el.append(dom.Text(' '));
  }
  var text = (doc.body?.text ?? doc.documentElement?.text ?? '')
      .replaceAll(_bridgeNotice, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final s = subject?.trim();
  if (s != null && s.isNotEmpty && text.startsWith(s)) {
    text = text.substring(s.length).trimLeft();
  }
  if (text.length <= max) return text;
  var cut = text.lastIndexOf(' ', max);
  if (cut < max * 0.6) cut = max;
  return '${text.substring(0, cut).trimRight()}…';
}

/// Ob [event] die als Datei angehängte Original-Mail ist.
bool isEmailHtmlFile(Event event) =>
    isEmailRoom(event.room) &&
    _htmlFileNames.contains(
      event.content.tryGet<String>('filename') ?? event.body,
    );

/// Die Hinweiszeilen der Bridge, die in der Vorschau nur stören.
final _bridgeNotice = RegExp(
  r'\[(Marketing-style HTML kept as attachment|Full HTML too large to send '
  r'inline|Email content is HTML-only)[^\]]*\]',
);

/// Vorschau je Event-ID: das HTML einer Mail nicht bei jedem Neuzeichnen parsen.
final _previews = _PreviewCache();

class _PreviewCache {
  final _map = <String, String>{};
  String? operator [](String key) => _map[key];
  void operator []=(String key, String value) {
    if (_map.length > 200) _map.clear();
    _map[key] = value;
  }
}

/// Weiterleitungskette je Event-ID: einmal parsen, dann bei jedem
/// Neuzeichnen und Aufklappen wiederverwenden.
final _chains = _ChainCache();

class _ChainCache {
  final _map = <String, EmailForwardChain>{};
  EmailForwardChain? operator [](String key) => _map[key];
  void operator []=(String key, EmailForwardChain value) {
    if (_map.length > 200) _map.clear();
    _map[key] = value;
  }
}

class EmailMessageCard extends StatelessWidget {
  final Event event;
  final Color textColor;

  const EmailMessageCard({
    required this.event,
    required this.textColor,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final subject = emailSubject(event);
    final isFile = event.messageType == MessageTypes.File;
    // Angehängte Original-Mail (Datei) hat keinen Text im Event, nur den
    // Hinweis — Verlauf wird nicht zurückgewonnen.
    final chain = isFile
        ? null
        : _chains[event.eventId] ??= parseEmailForwardChain(
            emailPlainTextWithLineBreaks(_textHtml(event)),
          );
    final hasChain = chain != null && chain.isNotEmpty;
    final preview = isFile
        ? L10n.of(context).chatEmailWithLayout
        : hasChain
        ? chain.currentPreview()
        : _previews[event.eventId] ??= emailPreviewText(
            _textHtml(event),
            subject: subject,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subject.isNotEmpty)
            Text(
              subject,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: textColor,
                fontWeight: FontWeight.bold,
                height: 1.3,
              ),
            ),
          if (preview.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              preview,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: textColor.withValues(alpha: isFile ? 0.8 : 1),
                height: 1.35,
              ),
            ),
          ],
          if (hasChain) ...[
            const SizedBox(height: 6),
            EmailForwardChainView(chain: chain, textColor: textColor),
          ],
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            icon: const Icon(Icons.mail_outline, size: 18),
            label: Text(L10n.of(context).chatEmailView),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EmailViewPage(event: event),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class EmailViewPage extends StatefulWidget {
  final Event event;

  const EmailViewPage({required this.event, super.key});

  @override
  State<EmailViewPage> createState() => _EmailViewPageState();
}

class _EmailViewPageState extends State<EmailViewPage> {
  /// Nicht unter Linux: dort zeigt [_window] die Mail.
  late final WebViewController _controller;
  String? _html;
  Object? _error;
  bool _remoteImages = false;

  /// Linux: das eigene Fenster mit der Mail (linux_web_window.dart).
  LinuxWebWindow? _window;
  File? _windowFile;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    if (PlatformInfos.isLinux) {
      _load();
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.disabled);
    // Auf macOS wirft das Plugin hier sofort (scrollView fehlt dort); den
    // weißen Hintergrund setzt dort das Dokument selbst (emailDocument).
    if (!PlatformInfos.isMacOS) {
      _controller.setBackgroundColor(Colors.white); // theme-ok: Mail-HTML
    }
    _controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) {
          final uri = Uri.tryParse(request.url);
          if (uri == null ||
              uri.scheme == 'about' ||
              uri.scheme == 'data' ||
              uri.scheme == 'file') {
            return NavigationDecision.navigate;
          }
          launchUrl(uri, mode: LaunchMode.externalApplication);
          return NavigationDecision.prevent;
        },
      ),
    );
    _load();
  }

  Future<void> _load() async {
    try {
      final html = await _emailHtml(widget.event);
      if (!mounted) return;
      setState(() => _html = html);
      await _show();
    } catch (e, s) {
      Logs().w('Mail nicht darstellbar', e, s);
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _show() => PlatformInfos.isLinux
      ? _showInWindow()
      : _controller.loadHtmlString(emailDocument(_html!, _remoteImages));

  /// Schreibt die Mail als Dokument in eine temporäre Datei.
  Future<File> _writeMailFile(String name, bool remoteImages) async {
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/messenger-mail-${widget.event.eventId}$name.html'.replaceAll(
        RegExp(r'[^\w/.\-]'),
        '_',
      ),
    );
    await file.writeAsString(emailDocument(_html!, remoteImages));
    return file;
  }

  Future<void> _openInBrowser() async {
    final file = await _writeMailFile('', true);
    await launchUrl(Uri.file(file.path));
  }

  /// Linux: zeigt die Mail im eigenen Fenster, als Datei mit derselben
  /// Content-Security-Policy wie sonst (kein Skript der Mail läuft). Ist das
  /// Fenster offen, lädt es neu (Bilder an/aus), sonst öffnet sich ein neues.
  Future<void> _showInWindow({bool reopen = false}) async {
    if (_opening) return;
    _opening = true;
    try {
      final file = await _writeMailFile('-window', _remoteImages);
      _windowFile = file;
      final url = Uri.file(file.path).toString();
      final window = _window;
      if (window != null && !window.isClosed && !reopen) {
        await window.launch(url);
        return;
      }
      // Neu statt nach vorn holen: Das Plugin kann ein Fenster nicht
      // in den Vordergrund bringen, ein neues kommt dort von selbst hin.
      _window = null;
      await window?.close();
      final opened = await LinuxWebWindow.open(
        url,
        title: emailSubject(widget.event),
        width: 900,
        height: 900,
        titleBar: const TitleBarOptions(
          showNavigation: false,
          showReload: false,
          showHost: false,
        ),
        onUrlRequest: (request) {
          switch (localDocumentNavigation(request, url)) {
            case LocalDocumentNavigation.allow:
              return true;
            case LocalDocumentNavigation.openExternally:
              launchUrl(
                Uri.parse(request),
                mode: LaunchMode.externalApplication,
              );
              return false;
            case LocalDocumentNavigation.block:
              return false;
          }
        },
      );
      if (!mounted) {
        await opened.close();
        return;
      }
      _window = opened;
    } catch (e, s) {
      Logs().w('Mailfenster unter Linux nicht geöffnet', e, s);
      if (mounted) setState(() => _error = e);
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    _window?.close();
    final file = _windowFile;
    if (file != null) {
      file.delete().catchError((_) => file);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.event.room;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          room.getDisplayNameWithoutBots(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          if (_html != null)
            TextButton.icon(
              // Messenger (Bewegung): das Symbol wechselt mit Blenden.
              icon: MotionSwitcher(
                child: Icon(
                  _remoteImages
                      ? Icons.hide_image_outlined
                      : Icons.image_outlined,
                  key: ValueKey(_remoteImages),
                ),
              ),
              label: Text(
                _remoteImages
                    ? L10n.of(context).chatEmailImagesOff
                    : L10n.of(context).chatEmailImagesLoad,
              ),
              onPressed: () {
                setState(() => _remoteImages = !_remoteImages);
                _show();
              },
            ),
          if (_html != null && (PlatformInfos.isMacOS || PlatformInfos.isLinux))
            IconButton(
              tooltip: L10n.of(context).networkLoginOpenInBrowser,
              icon: const Icon(Icons.open_in_new_outlined),
              onPressed: _openInBrowser,
            ),
        ],
      ),
      body: _error != null
          ? Center(child: Text(L10n.of(context).chatEmailLoadFailed))
          : _html == null
          ? const Center(child: CircularProgressIndicator.adaptive())
          : PlatformInfos.isLinux
          ? WebWindowHint(
              text: L10n.of(context).chatEmailOpenInWindow,
              buttonLabel: L10n.of(context).chatEmailShowAgain,
              onPressed: () => _showInWindow(reopen: true),
            )
          : WebViewWidget(controller: _controller),
    );
  }
}

/// Das HTML einer Text-Nachricht: formatted_body, sonst der (dekodierte) body.
String _textHtml(Event event) => event.isRichMessage
    ? event.formattedText
    : decodeQuotedPrintableIfNeeded(event.body);

/// Das HTML der Mail: aus dem Anhang oder aus der Nachricht.
Future<String> _emailHtml(Event event) async {
  if (event.messageType != MessageTypes.File) return _textHtml(event);
  final file = await event.downloadAndDecryptAttachment();
  var bytes = file.bytes;
  if (file.name.endsWith('.gz') ||
      (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b)) {
    bytes = GZipDecoder().decodeBytes(bytes);
  }
  return utf8.decode(bytes, allowMalformed: true);
}

/// Hüllt die Mail in ein Dokument mit Content-Security-Policy: kein Skript,
/// Bilder aus dem Netz nur mit [remoteImages]. Das meta-Tag vor dem HTML der
/// Mail landet beim Parsen im head, auch wenn die Mail ein eigenes `<html>` hat.
@visibleForTesting
String emailDocument(String html, bool remoteImages) {
  final img = remoteImages ? 'img-src data: https: http:' : 'img-src data:';
  const base =
      "default-src 'none'; style-src 'unsafe-inline' https:; "
      'font-src data: https:';
  final csp = '$base; $img';
  return '<meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="$csp">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<style>body{margin:0;padding:12px;background:#fff;color:#111;'
      'font-family:-apple-system,Helvetica,Arial,sans-serif}'
      'img{max-width:100%}</style>'
      '$html';
}
