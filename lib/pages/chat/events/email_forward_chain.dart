import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/chat/events/email_message.dart'
    show decodeQuotedPrintableIfNeeded;
import 'package:fluffychat/utils/plain_text_body.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:material_ui/material_ui.dart';

/// Messenger: aus dem HTML einer weitergeleiteten Mail die früheren Stufen
/// zurückgewinnen, damit der Verlauf unter der aktuellen Nachricht als
/// aufklappbare Zeitleiste gezeigt werden kann (Plan A).
///
/// Der Parser arbeitet auf dem Klartext der Mail mit erhaltenen Zeilenumbrüchen
/// und erkennt die üblichen Weiterleitungs-Marken:
///
/// - Outlook-Kopf: `Von: … <adresse>` + `Gesendet: …` + `An: …` + `Betreff: …`
///   (auch Englisch: `From/Sent/To/Subject` oder `Date`).
/// - Trenner: `------ Weitergeleitete Nachricht ------`, auch `Original
///   Message`, `Ursprüngliche Nachricht`, `Forwarded Message`, gefolgt von
///   Kopfzeilen.
/// - „schrieb“-Zeile: `Am … schrieb X <…>:` oder `On … X <…> wrote:`
///   (auch mehrzeilige Form).
///
/// Ein Kopf gilt erst als Stufe, wenn mindestens zwei Felder zusammenkommen
/// (`Von:` allein ist zu wenig — Signaturzeilen enthalten oft ähnliche Wörter).

class EmailForwardedStage {
  /// Anzeigename des Absenders ohne Adresse (`Marco Wertel`).
  final String? from;

  /// E-Mail-Adresse, wenn sie im Kopf stand.
  final String? address;

  /// Datum/Uhrzeit wie im Kopf — als Text, nicht geparst.
  final String? date;

  /// Betreff dieser Stufe, falls im Kopf.
  final String? subject;

  /// Text dieser Stufe ohne den Kopf, Zeilenumbrüche erhalten.
  final String body;

  const EmailForwardedStage({
    this.from,
    this.address,
    this.date,
    this.subject,
    required this.body,
  });

  /// Kurze Zeile für die Zeitleiste: Name (oder Adresse) · Datum.
  String label(String fallback) {
    final name = (from?.trim().isNotEmpty ?? false) ? from!.trim() : address;
    final d = date?.trim();
    if (name != null && name.isNotEmpty && d != null && d.isNotEmpty) {
      return '$name · $d';
    }
    return name ?? d ?? fallback;
  }
}

class EmailForwardChain {
  /// Was vor der ersten Weiterleitung steht — also der aktuelle Text.
  final String currentBody;

  /// Stufen in der Reihenfolge, in der sie im Text stehen: neueste zuerst.
  final List<EmailForwardedStage> stages;

  const EmailForwardChain({required this.currentBody, required this.stages});

  bool get isEmpty => stages.isEmpty;
  bool get isNotEmpty => stages.isNotEmpty;

  /// Einzeilige Vorschau aus [currentBody], höchstens [max] Zeichen, an einer
  /// Wortgrenze gekürzt — für die Mail-Karte, wenn der ganze Verlauf sonst
  /// hineindrücken würde.
  String currentPreview({int max = 350}) {
    final text = currentBody.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length <= max) return text;
    var cut = text.lastIndexOf(' ', max);
    if (cut < max * 0.6) cut = max;
    return '${text.substring(0, cut).trimRight()}…';
  }
}

/// Entpackt den Klartext der Mail aus [html], mit Zeilenumbrüchen an
/// Block-Elementen und `<br>`, ohne `<head>`, `<style>`, `<script>`.
String emailPlainTextWithLineBreaks(String html) {
  final doc = html_parser.parse(decodeQuotedPrintableIfNeeded(html));
  removeHtmlDocumentParts(doc);
  for (final el in doc.querySelectorAll('br')) {
    el.replaceWith(dom.Text('\n'));
  }
  const blockSelector =
      'p, div, tr, li, h1, h2, h3, h4, h5, h6, blockquote, hr, pre';
  for (final el in doc.querySelectorAll(blockSelector)) {
    el.append(dom.Text('\n'));
  }
  // `<td>` trennen Zellen in derselben Zeile, deshalb nur einen Leerraum.
  for (final el in doc.querySelectorAll('td, th')) {
    el.append(dom.Text(' '));
  }
  var text = doc.body?.text ?? doc.documentElement?.text ?? '';
  // Leerraum pro Zeile zusammenziehen, aber die Zeilen bewahren.
  text = text
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t\u00A0]+'), ' ').trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return text;
}

/// Zerlegt den Mail-Klartext in die aktuelle Nachricht und die früheren Stufen.
/// Erkennt nichts → eine leere Kette mit dem ganzen Text als [currentBody].
EmailForwardChain parseEmailForwardChain(String plainText) {
  final lines = plainText.split('\n');
  final markers = <_Marker>[];
  var i = 0;
  while (i < lines.length) {
    final m = _detectMarker(lines, i);
    if (m != null) {
      markers.add(m);
      i = m.bodyStart;
      continue;
    }
    i++;
  }
  if (markers.isEmpty) {
    return EmailForwardChain(currentBody: plainText, stages: const []);
  }
  final current = _joinLines(lines, 0, markers.first.headerStart);
  final stages = <EmailForwardedStage>[];
  for (var k = 0; k < markers.length; k++) {
    final bodyEnd = k + 1 < markers.length
        ? markers[k + 1].headerStart
        : lines.length;
    final body = _joinLines(lines, markers[k].bodyStart, bodyEnd);
    stages.add(
      EmailForwardedStage(
        from: markers[k].from,
        address: markers[k].address,
        date: markers[k].date,
        subject: markers[k].subject,
        body: body,
      ),
    );
  }
  return EmailForwardChain(currentBody: current, stages: stages);
}

String _joinLines(List<String> lines, int start, int end) {
  if (end <= start) return '';
  return lines
      .sublist(start, end)
      .join('\n')
      .replaceAll(RegExp(r'^\n+'), '')
      .replaceAll(RegExp(r'\n+$'), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n');
}

class _Marker {
  final int headerStart;
  final int bodyStart;
  final String? from;
  final String? address;
  final String? date;
  final String? subject;

  _Marker({
    required this.headerStart,
    required this.bodyStart,
    this.from,
    this.address,
    this.date,
    this.subject,
  });
}

// `------ Weitergeleitete Nachricht ------`, auch Englisch.
final _divider = RegExp(
  r'^[-—_=*]{2,}\s*'
  r'(weitergeleitete nachricht|urspr[üu]ngliche nachricht|'
  r'original[- ]?message|forwarded message|original[- ]?nachricht|'
  r'begin forwarded message|anfang der weitergeleiteten nachricht)'
  r'\s*[-—_=*]{0,}\s*:?\s*$',
  caseSensitive: false,
);

// „Am 28.12.2026 um 08:10 schrieb Marco Wertel <marco@…>:“
// (Deutsch/Französisch: Verb vor dem Namen.)
final _wroteLineDe = RegExp(
  r'^(?:Am|Le)\s+(?<date>.+?)\s+'
  r'(?:schrieb|écrivait|a écrit)\s+'
  r'(?<who>.+?)\s*:\s*$',
);

// „On Mon, Dec 28 2026 at 8:10, Marco Wertel <marco@…> wrote:“
// (Englisch/Spanisch: Name vor dem Verb. Datum ist gierig, sodass Kommata
// darin zum Datum gehören — der letzte „,␣“ vor „WHO wrote:“ trennt.)
final _wroteLineEn = RegExp(
  r'^(?:On|El)\s+(?<date>.+)\s*,\s+'
  r'(?<who>.+?)\s+(?:wrote|escribió)\s*:\s*$',
);

final _fieldLine = RegExp(
  r'^\s*(?<key>Von|From|Gesendet|Sent|Datum|Date|An|To|Cc|CC|Kopie|Betreff|Subject)'
  r'\s*:\s*(?<value>.+?)\s*$',
);

final _nameAndAddress = RegExp(r'^(?<name>.+?)\s*<\s*(?<addr>[^>]+?)\s*>\s*$');

/// Prüft, ob an [i] ein Weiterleitungs-Kopf beginnt. Gibt den Treffer mit
/// Kopf-Endpunkt und geparsten Feldern zurück, sonst null.
_Marker? _detectMarker(List<String> lines, int i) {
  final line = lines[i].trim();

  // 1. Trenner: `---- Weitergeleitete Nachricht ----`.
  if (_divider.hasMatch(line)) {
    final after = _parseHeader(lines, i + 1);
    return _Marker(
      headerStart: i,
      bodyStart: after.bodyStart,
      from: after.from,
      address: after.address,
      date: after.date,
      subject: after.subject,
    );
  }

  // 2. „Am … schrieb … :“ oder „On …, … wrote:“ einzeilig.
  final m = _wroteLineDe.firstMatch(line) ?? _wroteLineEn.firstMatch(line);
  if (m != null) {
    final who = m.namedGroup('who')!.trim();
    final addr = _nameAndAddress.firstMatch(who);
    return _Marker(
      headerStart: i,
      bodyStart: i + 1,
      from: (addr?.namedGroup('name') ?? who).trim(),
      address: addr?.namedGroup('addr')?.trim(),
      date: m.namedGroup('date')?.trim(),
    );
  }

  // 3. „Am …\n schrieb X <…>:“ zweizeilig (Outlook für Mobile).
  if (RegExp(r'^(Am|On)\s+').hasMatch(line) && i + 1 < lines.length) {
    final joined = '$line ${lines[i + 1].trim()}';
    final m2 =
        _wroteLineDe.firstMatch(joined) ?? _wroteLineEn.firstMatch(joined);
    if (m2 != null) {
      final who = m2.namedGroup('who')!.trim();
      final addr = _nameAndAddress.firstMatch(who);
      return _Marker(
        headerStart: i,
        bodyStart: i + 2,
        from: (addr?.namedGroup('name') ?? who).trim(),
        address: addr?.namedGroup('addr')?.trim(),
        date: m2.namedGroup('date')?.trim(),
      );
    }
  }

  // 4. Outlook-Kopfzeilen: `Von: …` plus mindestens eins von
  //    `Gesendet/Sent/Date/An/To/Betreff/Subject` in den nächsten Zeilen.
  final head = _parseHeader(lines, i);
  if (head.fieldsFound >= 2 && head.from != null) {
    return _Marker(
      headerStart: i,
      bodyStart: head.bodyStart,
      from: head.from,
      address: head.address,
      date: head.date,
      subject: head.subject,
    );
  }

  return null;
}

class _Header {
  final int bodyStart;
  final int fieldsFound;
  final String? from;
  final String? address;
  final String? date;
  final String? subject;

  _Header({
    required this.bodyStart,
    required this.fieldsFound,
    this.from,
    this.address,
    this.date,
    this.subject,
  });
}

/// Liest ab [start] die Kopfzeilen `Von/Gesendet/An/Betreff` und ihre
/// englischen Entsprechungen. Höchstens 12 Zeilen, Leerzeilen trennen.
_Header _parseHeader(List<String> lines, int start) {
  String? from;
  String? address;
  String? date;
  String? subject;
  var found = 0;
  var i = start;
  var blankSeen = false;
  while (i < lines.length && i - start < 12) {
    final raw = lines[i];
    final line = raw.trim();
    if (line.isEmpty) {
      if (found > 0) {
        // Leerzeile nach dem Kopf = Ende des Kopfes.
        i++;
        blankSeen = true;
        break;
      }
      i++;
      continue;
    }
    final m = _fieldLine.firstMatch(line);
    if (m == null) {
      if (found == 0) {
        return _Header(bodyStart: start, fieldsFound: 0);
      }
      break;
    }
    final key = m.namedGroup('key')!.toLowerCase();
    final value = m.namedGroup('value')!.trim();
    switch (key) {
      case 'von':
      case 'from':
        final na = _nameAndAddress.firstMatch(value);
        from = (na?.namedGroup('name') ?? value).trim();
        address = na?.namedGroup('addr')?.trim();
      case 'gesendet':
      case 'sent':
      case 'date':
      case 'datum':
        date = value;
      case 'betreff':
      case 'subject':
        subject = value;
      // an/to/cc: nicht ausgewertet.
    }
    found++;
    i++;
  }
  final bodyStart = blankSeen ? i : i;
  return _Header(
    bodyStart: bodyStart,
    fieldsFound: found,
    from: from,
    address: address,
    date: date,
    subject: subject,
  );
}

/// Aufklappbarer Verlauf unter der Mail-Karte: pro Stufe Kopfzeile (Name ·
/// Datum) und der Text, ein Strich an der linken Seite als Zitat-Marke.
class EmailForwardChainView extends StatefulWidget {
  final EmailForwardChain chain;
  final Color textColor;

  const EmailForwardChainView({
    required this.chain,
    required this.textColor,
    super.key,
  });

  @override
  State<EmailForwardChainView> createState() => _EmailForwardChainViewState();
}

class _EmailForwardChainViewState extends State<EmailForwardChainView> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final stages = widget.chain.stages;
    final textColor = widget.textColor;
    final label = _open
        ? l10n.chatEmailForwardChainHide
        : l10n.chatEmailForwardChainShow(stages.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _open ? Icons.expand_less : Icons.forward_to_inbox_outlined,
                  size: 16,
                  color: textColor.withValues(alpha: 0.75),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: textColor.withValues(alpha: 0.85),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topLeft,
          child: _open
              ? Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final stage in stages)
                        _EmailForwardedStageCard(
                          stage: stage,
                          textColor: textColor,
                          fallbackLabel:
                              l10n.chatEmailForwardChainStageFallback,
                        ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _EmailForwardedStageCard extends StatelessWidget {
  final EmailForwardedStage stage;
  final Color textColor;
  final String fallbackLabel;

  const _EmailForwardedStageCard({
    required this.stage,
    required this.textColor,
    required this.fallbackLabel,
  });

  @override
  Widget build(BuildContext context) {
    final header = stage.label(fallbackLabel);
    final subject = stage.subject?.trim();
    final body = stage.body.trim();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              width: 3,
              margin: const EdgeInsetsDirectional.only(end: 10),
              decoration: BoxDecoration(
                color: textColor.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    header,
                    style: TextStyle(
                      color: textColor.withValues(alpha: 0.9),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  if (subject != null && subject.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      subject,
                      style: TextStyle(
                        color: textColor.withValues(alpha: 0.7),
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                        height: 1.25,
                      ),
                    ),
                  ],
                  if (body.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      body,
                      style: TextStyle(
                        color: textColor.withValues(alpha: 0.9),
                        fontSize: 13.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
