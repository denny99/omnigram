import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:fluffychat/file_preview/file_kind.dart';
import 'package:fluffychat/file_preview/office_converter.dart';
import 'package:fluffychat/file_preview/table_data.dart';
import 'package:fluffychat/file_preview/table_view.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _zip(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('filePreviewKindOf', () {
    FilePreviewKind kind(String name, [String? mime]) =>
        filePreviewKindOf(filename: name, mimetype: mime);

    test('nach Endung', () {
      expect(kind('Rechnung.PDF'), FilePreviewKind.pdf);
      expect(kind('liste.csv'), FilePreviewKind.delimited);
      expect(kind('daten.tsv'), FilePreviewKind.delimited);
      expect(kind('Budget.xlsx'), FilePreviewKind.spreadsheet);
      expect(kind('README.md'), FilePreviewKind.markdown);
      expect(kind('server.log'), FilePreviewKind.text);
      expect(kind('main.dart'), FilePreviewKind.text);
      expect(kind('Dockerfile'), FilePreviewKind.text);
      expect(kind('Brief.docx'), FilePreviewKind.office);
      expect(kind('alt.xls'), FilePreviewKind.office);
      expect(kind('Folien.pptx'), FilePreviewKind.office);
      expect(kind('text.odt'), FilePreviewKind.office);
      expect(kind('foto.heic'), FilePreviewKind.none);
      expect(kind('archiv.zip'), FilePreviewKind.none);
    });

    test('nach MIME-Typ, wenn die Endung fehlt', () {
      expect(kind('scan', 'application/pdf'), FilePreviewKind.pdf);
      expect(kind('x', 'text/csv; charset=utf-8'), FilePreviewKind.delimited);
      expect(kind('x', 'application/json'), FilePreviewKind.text);
      expect(
        kind(
          'x',
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        ),
        FilePreviewKind.office,
      );
      expect(
        kind('x', 'application/vnd.oasis.opendocument.text'),
        FilePreviewKind.office,
      );
      expect(kind('x', 'application/octet-stream'), FilePreviewKind.none);
    });

    test('erste Bytes korrigieren die Art', () {
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7\n…'));
      final text = Uint8List.fromList(utf8.encode('Hallo Welt\n'));
      final binary = Uint8List.fromList([0, 1, 2, 3, 0, 255]);
      expect(
        refineFilePreviewKind(FilePreviewKind.none, pdf),
        FilePreviewKind.pdf,
      );
      expect(
        refineFilePreviewKind(FilePreviewKind.pdf, text),
        FilePreviewKind.none,
      );
      expect(
        refineFilePreviewKind(FilePreviewKind.none, text),
        FilePreviewKind.text,
      );
      expect(
        refineFilePreviewKind(FilePreviewKind.none, binary),
        FilePreviewKind.none,
      );
      expect(
        refineFilePreviewKind(FilePreviewKind.spreadsheet, text),
        FilePreviewKind.none,
      );
    });
  });

  group('Text dekodieren', () {
    test('UTF-8 mit BOM', () {
      final bytes = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('Grüße'),
      ]);
      expect(decodePreviewText(bytes), 'Grüße');
    });

    test('Latin-1 als Rückfall (Excel unter Windows)', () {
      final bytes = Uint8List.fromList(latin1.encode('Größe;Maß'));
      expect(decodePreviewText(bytes), 'Größe;Maß');
    });

    test('UTF-16 LE mit BOM', () {
      final bytes = Uint8List.fromList([0xFF, 0xFE, 0x41, 0, 0xFC, 0]);
      expect(decodePreviewText(bytes), 'Aü');
    });
  });

  group('CSV', () {
    test('Semikolon wird erkannt (deutscher Excel-Export)', () {
      expect(sniffDelimiter('Name;Ort;Betrag\nA;B;1,50\nC;D;2,00\n'), ';');
      expect(sniffDelimiter('a,b,c\n1,2,3\n'), ',');
      expect(sniffDelimiter('a\tb\n1\t2\n'), '\t');
    });

    test('Anführungszeichen, Zeilenumbrüche und verdoppelte Quotes', () {
      final sheet = parseDelimited(
        'Name,Notiz\r\n"Müller, Hans","sagt ""Hallo""\nzweite Zeile"\r\nX,\r\n',
      );
      expect(sheet.rows, [
        ['Name', 'Notiz'],
        ['Müller, Hans', 'sagt "Hallo"\nzweite Zeile'],
        ['X', ''],
      ]);
      expect(sheet.truncated, isFalse);
      expect(sheet.columnCount, 2);
    });

    test('ohne Zeilenende am Schluss', () {
      expect(parseDelimited('a;b\n1;2').rows, [
        ['a', 'b'],
        ['1', '2'],
      ]);
    });

    test('kürzt bei zu vielen Zeilen', () {
      final text = List.generate(10, (i) => '$i,x').join('\n');
      final sheet = parseDelimited(text, maxRows: 4);
      expect(sheet.rows.length, 4);
      expect(sheet.truncated, isTrue);
      expect(parseDelimited(text, maxRows: 10).truncated, isFalse);
    });
  });

  group('xlsx', () {
    test('Blätter, geteilte Texte, Lücken und Zahlen', () {
      final bytes = _zip({
        'xl/workbook.xml':
            '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
            'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
            '<sheets><sheet name="Übersicht" sheetId="1" r:id="rId1"/>'
            '<sheet name="Leer" sheetId="2" r:id="rId2"/></sheets></workbook>',
        'xl/_rels/workbook.xml.rels':
            '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/>'
            '<Relationship Id="rId2" Target="/xl/worksheets/sheet2.xml"/></Relationships>',
        'xl/sharedStrings.xml':
            '<sst><si><t>Name</t></si><si><r><t>Be</t></r><r><t>trag</t></r></si></sst>',
        'xl/worksheets/sheet1.xml':
            '<worksheet><sheetData>'
            '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="C1" t="s"><v>1</v></c></row>'
            '<row r="3"><c r="A3" t="inlineStr"><is><t>Anna</t></is></c>'
            '<c r="C3"><f>1+1</f><v>2.5</v></c><c r="D3" t="b"><v>1</v></c></row>'
            '</sheetData></worksheet>',
        'xl/worksheets/sheet2.xml': '<worksheet><sheetData/></worksheet>',
      });
      final sheets = readXlsx(bytes);
      expect(sheets.map((s) => s.name), ['Übersicht', 'Leer']);
      expect(sheets.first.rows, [
        ['Name', '', 'Betrag'],
        <String>[],
        ['Anna', '', '2.5', 'TRUE'],
      ]);
      expect(sheets.last.rows, isEmpty);
    });
  });

  group('Office-Text ohne Konverter', () {
    test('docx: Absätze, Tabs, Umbrüche', () {
      final bytes = _zip({
        'word/document.xml':
            '<w:document xmlns:w="w"><w:body>'
            '<w:p><w:r><w:t>Sehr geehrte</w:t></w:r><w:r><w:t xml:space="preserve"> Frau Meier,</w:t></w:r></w:p>'
            '<w:p><w:r><w:t>A</w:t><w:tab/><w:t>B</w:t><w:br/><w:t>C</w:t></w:r></w:p>'
            '</w:body></w:document>',
      });
      expect(
        extractOfficeText(bytes, 'docx'),
        'Sehr geehrte Frau Meier,\nA\tB\nC',
      );
    });

    test('pptx: Folien in der richtigen Reihenfolge', () {
      String slide(String text) =>
          '<p:sld xmlns:p="p" xmlns:a="a"><a:p><a:r><a:t>$text</a:t></a:r></a:p></p:sld>';
      final bytes = _zip({
        'ppt/slides/slide10.xml': slide('Zehn'),
        'ppt/slides/slide2.xml': slide('Zwei'),
        'ppt/slides/slide1.xml': slide('Eins'),
      });
      expect(extractOfficeText(bytes, 'pptx'), 'Eins\n\nZwei\n\nZehn');
    });

    test('odt: Überschriften, Spans und Leerzeichen', () {
      final bytes = _zip({
        'content.xml':
            '<office:document-content xmlns:office="o" xmlns:text="t"><office:body><office:text>'
            '<text:h>Titel</text:h>'
            '<text:p>Hallo <text:span>Welt</text:span><text:s text:c="2"/>!</text:p>'
            '</office:text></office:body></office:document-content>',
      });
      expect(extractOfficeText(bytes, 'odt'), 'Titel\nHallo Welt  !');
    });

    test('kein Zip oder unbekannt: null', () {
      expect(extractOfficeText(Uint8List.fromList([1, 2, 3]), 'docx'), isNull);
      expect(extractOfficeText(_zip({'a.txt': 'x'}), 'doc'), isNull);
    });
  });

  test('Spaltennamen wie in Excel', () {
    expect(PreviewTableColumns.name(0), 'A');
    expect(PreviewTableColumns.name(25), 'Z');
    expect(PreviewTableColumns.name(26), 'AA');
    expect(PreviewTableColumns.name(701), 'ZZ');
    expect(PreviewTableColumns.name(702), 'AAA');
  });

  group('Konverter-Adresse', () {
    test('nur http(s) mit Host', () {
      expect(OfficeConverter.fromSetting(''), isNull);
      expect(OfficeConverter.fromSetting('ftp://x'), isNull);
      expect(OfficeConverter.fromSetting('kein link'), isNull);
      expect(
        OfficeConverter.fromSetting(
          ' https://family-price.de/convert-api/ ',
        )?.convertUrl.toString(),
        'https://family-price.de/convert-api/convert',
      );
      expect(
        OfficeConverter.fromSetting(
          'https://konverter.family-preis.de',
        )?.convertUrl.toString(),
        'https://konverter.family-preis.de/convert',
      );
    });

    test('Fehler je Statuscode', () {
      expect(
        OfficeConverterException.fromStatus(401).failure,
        OfficeConverterFailure.unauthorized,
      );
      expect(
        OfficeConverterException.fromStatus(413).failure,
        OfficeConverterFailure.tooLarge,
      );
      expect(
        OfficeConverterException.fromStatus(502).failure,
        OfficeConverterFailure.unreachable,
      );
      expect(
        OfficeConverterException.fromStatus(500).failure,
        OfficeConverterFailure.failed,
      );
    });
  });
}
