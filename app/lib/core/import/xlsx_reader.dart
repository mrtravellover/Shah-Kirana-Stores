import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// Minimal .xlsx reader: returns the FIRST sheet as rows of trimmed strings ('' for blank).
/// Values are read as text, so account numbers like "05040400000026" keep their leading zero
/// when the cell is stored as text. Throws [FormatException] for files that are not .xlsx.
List<List<String>> readFirstSheet(Uint8List bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('This is not an Excel (.xlsx) file.');
  }
  String? text(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final shared = <String>[];
  final sst = text('xl/sharedStrings.xml');
  if (sst != null) {
    for (final si in XmlDocument.parse(sst).findAllElements('si')) {
      shared.add(si.findAllElements('t').map((t) => t.innerText).join());
    }
  }

  final workbook = text('xl/workbook.xml');
  final rels = text('xl/_rels/workbook.xml.rels');
  if (workbook == null || rels == null) throw const FormatException('This is not an Excel (.xlsx) file.');
  final firstSheet = XmlDocument.parse(workbook).findAllElements('sheet').firstOrNull;
  if (firstSheet == null) throw const FormatException('The Excel file has no sheets.');
  final rid = firstSheet.attributes.firstWhere((a) => a.name.local == 'id').value;
  var target = XmlDocument.parse(rels)
      .findAllElements('Relationship')
      .firstWhere((r) => r.getAttribute('Id') == rid)
      .getAttribute('Target')!;
  if (target.startsWith('/')) target = target.substring(1);
  if (!target.startsWith('xl/')) target = 'xl/$target';
  final sheet = text(target);
  if (sheet == null) throw const FormatException('Could not read the first sheet.');

  final rows = <List<String>>[];
  for (final row in XmlDocument.parse(sheet).findAllElements('row')) {
    final cells = <int, String>{};
    for (final c in row.findElements('c')) {
      final ref = c.getAttribute('r') ?? '';
      final type = c.getAttribute('t');
      String value;
      if (type == 'inlineStr') {
        value = c.findAllElements('t').map((t) => t.innerText).join();
      } else {
        final v = c.getElement('v')?.innerText;
        if (v == null) continue;
        value = type == 's' ? shared[int.parse(v)] : v;
      }
      cells[_columnIndex(ref)] = value.trim();
    }
    if (cells.values.every((v) => v.isEmpty)) continue;
    final width = cells.keys.reduce((a, b) => a > b ? a : b) + 1;
    rows.add([for (var i = 0; i < width; i++) cells[i] ?? '']);
  }
  return rows;
}

int _columnIndex(String ref) {
  var n = 0;
  for (final ch in ref.codeUnits) {
    if (ch < 65 || ch > 90) break;
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}
