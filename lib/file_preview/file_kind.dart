import 'dart:typed_data';

/// Messenger (Anhang-Vorschau): welche Ansicht eine Datei in der App bekommt.
enum FilePreviewKind {
  /// PDF, gerendert mit pdfrx.
  pdf,

  /// Getrennte Werte (CSV, TSV), als Tabelle.
  delimited,

  /// Excel ab 2007 (xlsx, xlsm), als Tabelle.
  spreadsheet,

  /// Markdown, gerendert.
  markdown,

  /// Text, Logs, Quelltext, HTML als Quelle.
  text,

  /// Office-Dokumente: über den Konverter als PDF, sonst als Text.
  office,

  /// Keine Vorschau: wie bisher speichern.
  none,
}

const _textExtensions = {
  'txt', 'text', 'log', 'json', 'jsonl', 'ndjson', 'xml', 'yaml', 'yml', //
  'toml', 'ini', 'conf', 'cfg', 'env', 'properties', 'html', 'htm', 'css',
  'scss', 'js', 'mjs', 'ts', 'tsx', 'jsx', 'dart', 'py', 'rb', 'go', 'rs',
  'java', 'kt', 'kts', 'swift', 'c', 'h', 'cc', 'cpp', 'hpp', 'cs', 'php',
  'sh', 'bash', 'zsh', 'fish', 'ps1', 'bat', 'sql', 'graphql', 'proto',
  'gradle', 'cmake', 'diff', 'patch', 'srt', 'vtt', 'ics', 'vcf', 'gpx',
  'kml', 'svg', 'tex', 'bib', 'lua', 'r', 'pl', 'vue', 'svelte', 'gitignore',
  'dockerfile', 'makefile', 'eml',
};

const _markdownExtensions = {'md', 'markdown', 'mdown', 'mkd'};

const _delimitedExtensions = {'csv', 'tsv', 'tab'};

const _spreadsheetExtensions = {'xlsx', 'xlsm'};

const _officeExtensions = {
  'doc', 'docx', 'docm', 'dot', 'dotx', 'odt', 'ott', 'rtf', 'pages', //
  'xls', 'ods', 'ots', 'numbers', 'ppt', 'pptx', 'pps', 'ppsx', 'odp',
  'otp', 'key', 'odg', 'vsd', 'vsdx', 'pub', 'wpd',
};

const _officeMimeTypes = {
  'application/msword',
  'application/vnd.ms-excel',
  'application/vnd.ms-powerpoint',
  'application/rtf',
  'text/rtf',
};

/// Dateiendung in Kleinbuchstaben, ohne Punkt; leer, wenn es keine gibt.
String fileExtensionOf(String filename) {
  final name = filename.split('/').last.toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) {
    // „Dockerfile“, „Makefile“: der Name selbst.
    return name == 'dockerfile' || name == 'makefile' ? name : '';
  }
  return name.substring(dot + 1);
}

/// Bestimmt die Ansicht aus Dateiname und MIME-Typ. Bridges schicken oft
/// `application/octet-stream`; dann zählt die Endung, und
/// [refineFilePreviewKind] prüft nach dem Laden die ersten Bytes.
FilePreviewKind filePreviewKindOf({
  required String filename,
  String? mimetype,
}) {
  final ext = fileExtensionOf(filename);
  final mime = (mimetype ?? '').toLowerCase().split(';').first.trim();

  if (ext == 'pdf' || mime == 'application/pdf') return FilePreviewKind.pdf;
  if (_spreadsheetExtensions.contains(ext) ||
      mime ==
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet') {
    return FilePreviewKind.spreadsheet;
  }
  if (_delimitedExtensions.contains(ext) ||
      mime == 'text/csv' ||
      mime == 'text/tab-separated-values') {
    return FilePreviewKind.delimited;
  }
  if (_markdownExtensions.contains(ext) || mime == 'text/markdown') {
    return FilePreviewKind.markdown;
  }
  if (_officeExtensions.contains(ext) ||
      _officeMimeTypes.contains(mime) ||
      mime.startsWith('application/vnd.openxmlformats-officedocument.') ||
      mime.startsWith('application/vnd.oasis.opendocument.')) {
    return FilePreviewKind.office;
  }
  if (_textExtensions.contains(ext) ||
      mime.startsWith('text/') ||
      mime == 'application/json' ||
      mime == 'application/xml' ||
      mime == 'application/x-yaml' ||
      mime == 'application/javascript') {
    return FilePreviewKind.text;
  }
  return FilePreviewKind.none;
}

/// Korrigiert die Ansicht anhand der ersten Bytes der geladenen Datei,
/// z. B. ein PDF ohne Endung oder eine „.pdf“, die keine ist.
FilePreviewKind refineFilePreviewKind(FilePreviewKind kind, Uint8List bytes) {
  final isPdf =
      bytes.length >= 5 &&
      bytes[0] == 0x25 && // %
      bytes[1] == 0x50 && // P
      bytes[2] == 0x44 && // D
      bytes[3] == 0x46 && // F
      bytes[4] == 0x2D; // -
  if (isPdf) return FilePreviewKind.pdf;
  if (kind == FilePreviewKind.pdf) return FilePreviewKind.none;

  final isZip =
      bytes.length >= 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      bytes[2] == 0x03 &&
      bytes[3] == 0x04;
  if (kind == FilePreviewKind.spreadsheet && !isZip) {
    return FilePreviewKind.none;
  }
  if (kind == FilePreviewKind.none && looksLikeText(bytes)) {
    return FilePreviewKind.text;
  }
  return kind;
}

/// Grobe Prüfung auf Text: keine Null-Bytes und kaum Steuerzeichen in den
/// ersten 4 KB.
bool looksLikeText(Uint8List bytes) {
  if (bytes.isEmpty) return false;
  final end = bytes.length < 4096 ? bytes.length : 4096;
  var control = 0;
  for (var i = 0; i < end; i++) {
    final b = bytes[i];
    if (b == 0) return false;
    if (b < 0x09 || (b > 0x0D && b < 0x20)) control++;
  }
  return control * 100 < end;
}

/// Bis zu dieser Größe zeigt die App eine Vorschau; größere Dateien werden
/// wie bisher gespeichert.
const filePreviewMaxBytes = 50 * 1024 * 1024;
