import 'dart:math' as math;

import 'package:fluffychat/file_preview/table_data.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:material_ui/material_ui.dart';

/// Messenger (Anhang-Vorschau): Tabellen aus CSV und xlsx. Mehrere Blätter
/// bekommen Reiter unten wie in Excel.
class PreviewTables extends StatelessWidget {
  final List<PreviewSheet> sheets;

  const PreviewTables({required this.sheets, super.key});

  @override
  Widget build(BuildContext context) {
    if (sheets.isEmpty) {
      return Center(child: Text(L10n.of(context).filePreviewSheetEmpty));
    }
    if (sheets.length == 1) return PreviewTable(sheet: sheets.single);
    return DefaultTabController(
      length: sheets.length,
      child: Column(
        children: [
          Expanded(
            child: TabBarView(
              physics: const NeverScrollableScrollPhysics(),
              children: [for (final s in sheets) PreviewTable(sheet: s)],
            ),
          ),
          Material(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: SafeArea(
              top: false,
              child: TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final s in sheets) Tab(text: s.name)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Eine Tabelle mit Spaltenbuchstaben oben und Zeilennummern links. Die
/// Zeilen werden erst beim Scrollen gebaut; die Spaltenbreiten richten sich
/// nach den ersten 200 Zeilen.
class PreviewTable extends StatefulWidget {
  final PreviewSheet sheet;

  const PreviewTable({required this.sheet, super.key});

  @override
  State<PreviewTable> createState() => _PreviewTableState();
}

class _PreviewTableState extends State<PreviewTable>
    with AutomaticKeepAliveClientMixin {
  static const _rowHeight = 32.0;
  static const _charWidth = 7.5;
  static const _minColumn = 48.0;
  static const _maxColumn = 320.0;

  final _horizontal = ScrollController();
  final _vertical = ScrollController();
  late List<double> _widths;
  late double _numberWidth;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  @override
  void didUpdateWidget(PreviewTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sheet != widget.sheet) _measure();
  }

  void _measure() {
    final sheet = widget.sheet;
    final columns = sheet.columnCount;
    _widths = List.filled(columns, _minColumn);
    for (final row in sheet.rows.take(200)) {
      for (var c = 0; c < row.length; c++) {
        final longest = row[c]
            .split('\n')
            .fold(0, (max, line) => math.max(max, line.length));
        _widths[c] = math.max(
          _widths[c],
          math.min(_maxColumn, longest * _charWidth + 16),
        );
      }
    }
    _numberWidth = math.max(40, '${sheet.rows.length}'.length * 9.0 + 16);
  }

  @override
  void dispose() {
    _horizontal.dispose();
    _vertical.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final sheet = widget.sheet;
    if (sheet.rows.isEmpty) {
      return Center(child: Text(l10n.filePreviewSheetEmpty));
    }
    final totalWidth =
        _numberWidth + _widths.fold(0.0, (sum, width) => sum + width);
    final grid = theme.colorScheme.outlineVariant;
    final headerColor = theme.colorScheme.surfaceContainerHigh;
    final headerStyle = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final cellStyle = theme.textTheme.bodyMedium;

    Widget cell(
      String text,
      double width, {
      TextStyle? style,
      Color? color,
      TextAlign align = TextAlign.start,
    }) => Container(
      width: width,
      height: _rowHeight,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      alignment: align == TextAlign.start
          ? Alignment.centerLeft
          : Alignment.center,
      decoration: BoxDecoration(
        color: color,
        border: Border(
          right: BorderSide(color: grid, width: 0.5),
          bottom: BorderSide(color: grid, width: 0.5),
        ),
      ),
      child: Text(
        text.replaceAll('\n', ' ⏎ '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: align,
        style: style,
      ),
    );

    final header = Row(
      children: [
        cell('', _numberWidth, color: headerColor),
        for (var c = 0; c < _widths.length; c++)
          cell(
            PreviewTableColumns.name(c),
            _widths[c],
            style: headerStyle,
            color: headerColor,
            align: TextAlign.center,
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sheet.truncated)
          Material(
            color: theme.colorScheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                l10n.filePreviewTruncatedRows(sheet.rows.length),
                style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
              ),
            ),
          ),
        Expanded(
          child: Scrollbar(
            controller: _horizontal,
            thumbVisibility: true,
            notificationPredicate: (n) => n.depth == 0,
            child: SingleChildScrollView(
              controller: _horizontal,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: totalWidth,
                child: Column(
                  children: [
                    header,
                    Expanded(
                      child: Scrollbar(
                        controller: _vertical,
                        child: ListView.builder(
                          controller: _vertical,
                          itemExtent: _rowHeight,
                          itemCount: sheet.rows.length,
                          itemBuilder: (context, r) {
                            final row = sheet.rows[r];
                            return Row(
                              children: [
                                cell(
                                  '${r + 1}',
                                  _numberWidth,
                                  style: headerStyle,
                                  color: headerColor,
                                  align: TextAlign.center,
                                ),
                                for (var c = 0; c < _widths.length; c++)
                                  cell(
                                    c < row.length ? row[c] : '',
                                    _widths[c],
                                    style: cellStyle,
                                  ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Spaltennamen wie in Excel: 0 → A, 25 → Z, 26 → AA.
abstract final class PreviewTableColumns {
  static String name(int index) {
    var n = index + 1;
    final out = <String>[];
    while (n > 0) {
      final rem = (n - 1) % 26;
      out.insert(0, String.fromCharCode(65 + rem));
      n = (n - 1) ~/ 26;
    }
    return out.join();
  }
}
