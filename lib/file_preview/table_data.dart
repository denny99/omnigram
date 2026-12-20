import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Messenger (Anhang-Vorschau): eine Tabelle zum Anzeigen. Zeilen können
/// verschieden lang sein.
class PreviewSheet {
  final String name;
  final List<List<String>> rows;

  /// true, wenn nicht alle Zeilen geladen wurden ([previewMaxRows]).
  final bool truncated;

  const PreviewSheet({
    required this.name,
    required this.rows,
    this.truncated = false,
  });

  int get columnCount =>
      rows.fold(0, (max, row) => row.length > max ? row.length : max);
}

/// Mehr Zeilen zeigt die Vorschau nicht.
const previewMaxRows = 5000;

/// Mehr Zeichen zeigt die Textansicht nicht.
const previewMaxTextChars = 1024 * 1024;

/// Text aus Bytes: UTF-8 (mit oder ohne BOM), UTF-16 mit BOM, sonst Latin-1
/// (alte Excel-Exporte unter Windows).
String decodePreviewText(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return utf8.decode(bytes.sublist(3), allowMalformed: true);
  }
  if (bytes.length >= 2) {
    final le = bytes[0] == 0xFF && bytes[1] == 0xFE;
    final be = bytes[0] == 0xFE && bytes[1] == 0xFF;
    if (le || be) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add(
          le ? bytes[i] | (bytes[i + 1] << 8) : (bytes[i] << 8) | bytes[i + 1],
        );
      }
      return String.fromCharCodes(units);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return latin1.decode(bytes);
  }
}

/// Erkennt das Trennzeichen an den ersten Zeilen: das Zeichen aus
/// `,` `;` Tab `|`, das außerhalb von Anführungszeichen am häufigsten und
/// am gleichmäßigsten vorkommt.
String sniffDelimiter(String text) {
  const candidates = [',', ';', '\t', '|'];
  final lines = const LineSplitter()
      .convert(text.length > 20000 ? text.substring(0, 20000) : text)
      .where((l) => l.trim().isNotEmpty)
      .take(10)
      .toList();
  if (lines.isEmpty) return ',';
  var best = ',';
  var bestScore = 0.0;
  for (final c in candidates) {
    final counts = lines.map((l) => _countOutsideQuotes(l, c)).toList();
    final min = counts.reduce((a, b) => a < b ? a : b);
    if (min == 0) continue;
    final same = counts.where((n) => n == counts.first).length;
    final score = min + same / counts.length;
    if (score > bestScore) {
      bestScore = score;
      best = c;
    }
  }
  return best;
}

int _countOutsideQuotes(String line, String delimiter) {
  var inQuotes = false;
  var count = 0;
  for (var i = 0; i < line.length; i++) {
    final ch = line[i];
    if (ch == '"') inQuotes = !inQuotes;
    if (!inQuotes && ch == delimiter) count++;
  }
  return count;
}

/// Liest CSV/TSV nach RFC 4180: Felder in Anführungszeichen dürfen
/// Trennzeichen, Zeilenumbrüche und verdoppelte Anführungszeichen enthalten.
PreviewSheet parseDelimited(
  String text, {
  String? delimiter,
  String name = '',
  int maxRows = previewMaxRows,
}) {
  final sep = delimiter ?? sniffDelimiter(text);
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var inQuotes = false;
  var truncated = false;
  var i = 0;

  void endField() {
    row.add(field.toString());
    field.clear();
  }

  bool endRow() {
    endField();
    if (!(row.length == 1 && row.first.isEmpty)) rows.add(row);
    row = <String>[];
    if (rows.length >= maxRows) {
      truncated = true;
      return false;
    }
    return true;
  }

  while (i < text.length) {
    final ch = text[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          field.write('"');
          i += 2;
          continue;
        }
        inQuotes = false;
      } else {
        field.write(ch);
      }
      i++;
      continue;
    }
    if (ch == '"' && field.isEmpty) {
      inQuotes = true;
    } else if (ch == sep) {
      endField();
    } else if (ch == '\r' || ch == '\n') {
      if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      if (!endRow()) break;
    } else {
      field.write(ch);
    }
    i++;
  }
  if (truncated) {
    // Nur abgeschnitten, wenn danach noch etwas kommt.
    truncated = text.substring(i + 1).trim().isNotEmpty;
  } else if (field.isNotEmpty || row.isNotEmpty) {
    endRow();
    truncated = false;
  }
  return PreviewSheet(name: name, rows: rows, truncated: truncated);
}

/// Liest die Blätter einer xlsx-Datei: Werte als Text, wie gespeichert
/// (ohne Zahlenformat). Formeln zeigen ihr zuletzt berechnetes Ergebnis.
List<PreviewSheet> readXlsx(Uint8List bytes, {int maxRows = previewMaxRows}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  XmlDocument? xmlOf(String path) {
    final file = archive.findFile(path);
    if (file == null) return null;
    return XmlDocument.parse(utf8.decode(file.content, allowMalformed: true));
  }

  final shared = <String>[];
  final sst = xmlOf('xl/sharedStrings.xml');
  if (sst != null) {
    for (final si in sst.findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  // Blattnamen und Pfade über workbook.xml und die Beziehungen.
  final targets = <String, String>{};
  final rels = xmlOf('xl/_rels/workbook.xml.rels');
  if (rels != null) {
    for (final rel in rels.findAllElements('Relationship')) {
      final id = rel.getAttribute('Id');
      final target = rel.getAttribute('Target');
      if (id == null || target == null) continue;
      targets[id] = target.startsWith('/') ? target.substring(1) : 'xl/$target';
    }
  }
  final sheets = <PreviewSheet>[];
  final workbook = xmlOf('xl/workbook.xml');
  final entries = <(String, String)>[];
  if (workbook != null) {
    for (final sheet in workbook.findAllElements('sheet')) {
      final name = sheet.getAttribute('name') ?? '';
      final rid = sheet.attributes
          .where((a) => a.name.local == 'id')
          .map((a) => a.value)
          .firstOrNull;
      final path = rid == null ? null : targets[rid];
      if (path != null) entries.add((name, path));
    }
  }
  if (entries.isEmpty) {
    for (final file in archive.files) {
      if (RegExp(r'^xl/worksheets/sheet\d+\.xml$').hasMatch(file.name)) {
        entries.add((file.name.split('/').last, file.name));
      }
    }
  }

  for (final (name, path) in entries) {
    final doc = xmlOf(path);
    if (doc == null) continue;
    final rows = <List<String>>[];
    var truncated = false;
    for (final row in doc.findAllElements('row')) {
      if (rows.length >= maxRows) {
        truncated = true;
        break;
      }
      final rowIndex = (int.tryParse(row.getAttribute('r') ?? '') ?? 0) - 1;
      // Leere Zeilen dazwischen auffüllen, damit Zeilennummern stimmen.
      while (rowIndex > rows.length && rows.length < maxRows) {
        rows.add(const []);
      }
      final cells = <String>[];
      for (final c in row.findElements('c')) {
        final col = _columnIndex(c.getAttribute('r'));
        if (col != null) {
          while (cells.length < col) {
            cells.add('');
          }
        }
        cells.add(_cellText(c, shared));
      }
      rows.add(cells);
    }
    while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
      rows.removeLast();
    }
    sheets.add(PreviewSheet(name: name, rows: rows, truncated: truncated));
  }
  return sheets;
}

/// „C7“ → 2 (Spalte, ab 0).
int? _columnIndex(String? ref) {
  if (ref == null) return null;
  var col = 0;
  var any = false;
  for (final unit in ref.codeUnits) {
    if (unit >= 65 && unit <= 90) {
      col = col * 26 + (unit - 64);
      any = true;
    } else {
      break;
    }
  }
  return any ? col - 1 : null;
}

String _cellText(XmlElement c, List<String> shared) {
  final type = c.getAttribute('t');
  if (type == 'inlineStr') {
    return c.findAllElements('t').map((t) => t.innerText).join();
  }
  final value = c.getElement('v')?.innerText ?? '';
  switch (type) {
    case 's':
      final i = int.tryParse(value);
      return i != null && i < shared.length ? shared[i] : '';
    case 'b':
      return value == '1' ? 'TRUE' : 'FALSE';
    default:
      return value;
  }
}

/// Text aus docx, pptx, xlsx-freien OpenDocument-Dateien (odt, odp, ods),
/// ein Absatz je Zeile; Folien und Seiten durch Leerzeilen getrennt.
/// Für die Ansicht ohne Konverter. Gibt null, wenn das Format nicht passt.
String? extractOfficeText(Uint8List bytes, String extension) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    return null;
  }
  String? read(String path) {
    final file = archive.findFile(path);
    return file == null
        ? null
        : utf8.decode(file.content, allowMalformed: true);
  }

  String paragraphs(String xml, String paragraphTag, String textTag) {
    final doc = XmlDocument.parse(xml);
    final lines = <String>[];
    for (final p in doc.descendantElements.where(
      (e) => e.name.qualified == paragraphTag,
    )) {
      final buffer = StringBuffer();
      for (final node in p.descendantElements) {
        final tag = node.name.qualified;
        if (tag == textTag) buffer.write(node.innerText);
        if (tag == 'w:tab' || tag == 'text:tab') buffer.write('\t');
        if (tag == 'w:br' || tag == 'a:br' || tag == 'text:line-break') {
          buffer.write('\n');
        }
        if (tag == 'text:s') {
          buffer.write(
            ' ' * (int.tryParse(node.getAttribute('text:c') ?? '') ?? 1),
          );
        }
      }
      lines.add(buffer.toString());
    }
    return lines.join('\n');
  }

  switch (extension) {
    case 'docx' || 'docm' || 'dotx':
      final xml = read('word/document.xml');
      return xml == null ? null : paragraphs(xml, 'w:p', 'w:t');
    case 'pptx' || 'ppsx':
      final slides =
          archive.files
              .where(
                (f) => RegExp(r'^ppt/slides/slide\d+\.xml$').hasMatch(f.name),
              )
              .toList()
            ..sort(
              (a, b) =>
                  _trailingNumber(a.name).compareTo(_trailingNumber(b.name)),
            );
      if (slides.isEmpty) return null;
      return slides
          .map(
            (f) => paragraphs(
              utf8.decode(f.content, allowMalformed: true),
              'a:p',
              'a:t',
            ).trim(),
          )
          .join('\n\n');
    case 'odt' || 'ott' || 'odp' || 'otp' || 'ods' || 'ots' || 'odg':
      final xml = read('content.xml');
      return xml == null ? null : _odfText(xml);
    default:
      return null;
  }
}

/// OpenDocument: Überschriften und Absätze in Reihenfolge, ein Absatz je
/// Zeile; Text steht direkt im Absatz oder in `text:span`.
String _odfText(String xml) {
  final lines = <String>[];
  void walk(XmlNode node, StringBuffer out) {
    for (final child in node.children) {
      if (child is XmlText) {
        out.write(child.value);
      } else if (child is XmlElement) {
        switch (child.name.qualified) {
          case 'text:s':
            out.write(
              ' ' * (int.tryParse(child.getAttribute('text:c') ?? '') ?? 1),
            );
          case 'text:tab':
            out.write('\t');
          case 'text:line-break':
            out.write('\n');
          case 'text:note':
            break; // Fußnoten nicht mitten in den Satz.
          default:
            walk(child, out);
        }
      }
    }
  }

  void visit(XmlElement element) {
    for (final child in element.childElements) {
      final tag = child.name.qualified;
      if (tag == 'text:p' || tag == 'text:h') {
        final out = StringBuffer();
        walk(child, out);
        lines.add(out.toString());
      } else {
        visit(child);
      }
    }
  }

  visit(XmlDocument.parse(xml).rootElement);
  return lines.join('\n');
}

int _trailingNumber(String path) =>
    int.tryParse(RegExp(r'(\d+)\.xml$').firstMatch(path)?.group(1) ?? '') ?? 0;
