import 'party_model.dart';

/// One party read from a spreadsheet row, with any problems found.
class ImportRow {
  ImportRow({
    required this.rowNumber,
    required this.name,
    required this.city,
    required this.gstin,
    required this.bank,
    required this.problems,
    this.warnings = const [],
    this.duplicate = false,
  });

  final int rowNumber; // as shown in Excel (header = row 1)
  final String name;
  final String city;
  final String gstin;
  final BankDetails bank;
  final List<String> problems;

  /// Imported anyway, with the bad field left blank.
  final List<String> warnings;
  bool duplicate;

  bool get canImport => problems.isEmpty && !duplicate;
}

class ImportPlan {
  ImportPlan(this.rows, {this.missingColumns = const []});
  final List<ImportRow> rows;
  final List<String> missingColumns;

  List<ImportRow> get ready => rows.where((r) => r.canImport).toList();
  List<ImportRow> get withProblems => rows.where((r) => r.problems.isNotEmpty).toList();
  List<ImportRow> get withWarnings => rows.where((r) => r.canImport && r.warnings.isNotEmpty).toList();
  List<ImportRow> get duplicates => rows.where((r) => r.problems.isEmpty && r.duplicate).toList();
}

/// Turns spreadsheet rows into parties. Finds columns by their heading (any order):
///   name: "NAME OF PARTY & CITY" / "PARTY" / "NAME"     city (optional): "CITY"
///   "ACCOUNT", "IFSC", "BANK", "GST"
/// If there is no separate city column, "AGRAWAL STORES - RATLAM" becomes
/// name "AGRAWAL STORES", city "RATLAM".
/// [existingNameKeys] are lower-case names already in the business; those rows are
/// marked duplicate and skipped, as are repeats inside the file.
ImportPlan planPartyImport(List<List<String>> sheet, Set<String> existingNameKeys) {
  if (sheet.isEmpty) return ImportPlan(const [], missingColumns: const ['party name']);

  final headerIndex = sheet.indexWhere((r) => r.any((c) => _norm(c).contains('PARTY') || _norm(c) == 'NAME'));
  if (headerIndex < 0) return ImportPlan(const [], missingColumns: const ['party name']);
  final header = sheet[headerIndex].map(_norm).toList();

  int find(bool Function(String h) test) => header.indexWhere(test);
  final nameCol = find((h) => h.contains('PARTY') || h == 'NAME' || h.startsWith('NAME '));
  final cityCol = find((h) => h == 'CITY' || h == 'PLACE');
  final accCol = find((h) => h.contains('ACCOUNT') || h.startsWith('A/C') || h.startsWith('AC NO'));
  final ifscCol = find((h) => h.contains('IFSC'));
  final bankCol = find((h) => h == 'BANK' || h.startsWith('BANK NAME') || (h.contains('BANK') && !h.contains('ACCOUNT')));
  final gstCol = find((h) => h.contains('GST'));

  final missing = <String>[if (nameCol < 0) 'party name'];
  if (missing.isNotEmpty) return ImportPlan(const [], missingColumns: missing);

  String cell(List<String> r, int i) => i >= 0 && i < r.length ? r[i] : '';

  final seen = <String>{};
  final rows = <ImportRow>[];
  for (var i = headerIndex + 1; i < sheet.length; i++) {
    final r = sheet[i];
    var name = PartyRules.clean(cell(r, nameCol));
    var city = PartyRules.clean(cell(r, cityCol));
    if (name.isEmpty) continue; // blank or serial-number-only row
    if (cityCol < 0) {
      final dash = name.lastIndexOf(' - ');
      if (dash > 0) {
        city = PartyRules.clean(name.substring(dash + 3));
        name = PartyRules.clean(name.substring(0, dash));
      }
    }
    var gst = PartyRules.code(cell(r, gstCol));
    final warnings = <String>[];
    if (PartyRules.gstError(gst) != null) {
      warnings.add('GST number "$gst" is not valid (${gst.length} characters), so it is left blank. Edit the party to add it.');
      gst = '';
    }
    final bank = BankDetails(
      accountNumber: _accountText(cell(r, accCol)),
      ifsc: PartyRules.code(cell(r, ifscCol)),
      bankName: PartyRules.clean(cell(r, bankCol)),
    );
    final problems = <String>[
      ?PartyRules.nameError(name),
      ?PartyRules.cityError(city),
      ?PartyRules.accountError(bank.accountNumber),
      ?PartyRules.ifscError(bank.ifsc),
      if (bank.bankName.length > 60) 'Bank name is too long',
    ];
    final key = PartyRules.key(name);
    final dup = existingNameKeys.contains(key) || !seen.add(key);
    rows.add(ImportRow(
      rowNumber: i + 1,
      name: name,
      city: city,
      gstin: gst,
      bank: bank,
      problems: problems,
      warnings: warnings,
      duplicate: dup,
    ));
  }
  return ImportPlan(rows);
}

String _norm(String s) => s.trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');

/// Excel may store long account numbers as numbers ("3.6547218986E10"). Expand those
/// back to digits; anything else is cleaned as text.
String _accountText(String raw) {
  final s = PartyRules.account(raw);
  final sci = RegExp(r'^(\d+)(?:\.(\d+))?[eE]\+?(\d+)$').firstMatch(s);
  if (sci != null) {
    final whole = sci.group(1)!;
    final frac = sci.group(2) ?? '';
    final exp = int.parse(sci.group(3)!);
    if (frac.length <= exp) return whole + frac.padRight(exp, '0');
  }
  if (RegExp(r'^\d+\.0+$').hasMatch(s)) return s.substring(0, s.indexOf('.'));
  return s;
}
