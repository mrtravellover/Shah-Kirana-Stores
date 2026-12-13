import 'package:uuid/uuid.dart';

import '../../core/money/money.dart';

/// Entry modes: many parties (bulk), one party first, or a single bill.
enum EntryMode { bulk, party, single }

/// One row being typed. [id] becomes the bill id: fixed when the row is created, so a
/// retried save can never create the same bill twice.
class DraftRow {
  DraftRow({
    String? id,
    this.partyId,
    this.partyName = '',
    this.billNumber = '',
    this.description = '',
    this.amountText = '',
    this.date,
    this.duplicateAck = false,
    this.duplicateReason = '',
  }) : id = id ?? const Uuid().v4();

  final String id;
  String? partyId;
  String partyName;
  String billNumber;
  String description;
  String amountText;
  String? date; // null = the entry date
  bool duplicateAck;
  String duplicateReason;

  bool get isBlank =>
      (partyId == null || partyId!.isEmpty) &&
      billNumber.trim().isEmpty &&
      description.trim().isEmpty &&
      amountText.trim().isEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'partyId': partyId,
        'partyName': partyName,
        'billNumber': billNumber,
        'description': description,
        'amountText': amountText,
        'date': date,
        'duplicateAck': duplicateAck,
        'duplicateReason': duplicateReason,
      };

  factory DraftRow.fromJson(Map<String, dynamic> j) => DraftRow(
        id: j['id'] as String?,
        partyId: j['partyId'] as String?,
        partyName: j['partyName'] as String? ?? '',
        billNumber: j['billNumber'] as String? ?? '',
        description: j['description'] as String? ?? '',
        amountText: j['amountText'] as String? ?? '',
        date: j['date'] as String?,
        duplicateAck: j['duplicateAck'] == true,
        duplicateReason: j['duplicateReason'] as String? ?? '',
      );
}

/// A whole entry screen's work, kept on the device until it is saved.
class EntryDraft {
  EntryDraft({
    String? draftId,
    required this.mode,
    required this.entryDate,
    this.note = '',
    this.partyId,
    this.partyName = '',
    List<DraftRow>? rows,
    this.sending = false,
  })  : draftId = draftId ?? const Uuid().v4(),
        rows = rows ?? [DraftRow()];

  final String draftId;
  final EntryMode mode;
  String entryDate;
  String note;
  String? partyId; // party-first mode
  String partyName;
  List<DraftRow> rows;

  /// True once a save was started and not confirmed: the next save first checks which
  /// bills already reached the server.
  bool sending;

  String dateOf(DraftRow r) => r.date ?? entryDate;
  String? partyOf(DraftRow r) => mode == EntryMode.party ? partyId : r.partyId;
  String partyNameOf(DraftRow r) => mode == EntryMode.party ? partyName : r.partyName;

  List<DraftRow> get filledRows => rows.where((r) => !r.isBlank).toList();

  /// Bills and total of rows whose amount parses (for the header and Save button).
  (int, int) get totals {
    var count = 0;
    var sum = 0;
    for (final r in filledRows) {
      final p = tryParseRupeesToPaise(r.amountText);
      if (p != null && p > 0) {
        count++;
        sum += p;
      }
    }
    return (count, sum);
  }

  Map<String, dynamic> toJson() => {
        'draftId': draftId,
        'mode': mode.name,
        'entryDate': entryDate,
        'note': note,
        'partyId': partyId,
        'partyName': partyName,
        'rows': [for (final r in rows) r.toJson()],
        'sending': sending,
      };

  factory EntryDraft.fromJson(Map<String, dynamic> j) => EntryDraft(
        draftId: j['draftId'] as String?,
        mode: EntryMode.values.firstWhere((m) => m.name == j['mode'], orElse: () => EntryMode.bulk),
        entryDate: j['entryDate'] as String,
        note: j['note'] as String? ?? '',
        partyId: j['partyId'] as String?,
        partyName: j['partyName'] as String? ?? '',
        rows: [for (final r in (j['rows'] as List? ?? const [])) DraftRow.fromJson(Map<String, dynamic>.from(r as Map))],
        sending: j['sending'] == true,
      );
}

/// Clean bill number as stored: trimmed, single spaces. The duplicate key is its upper-case.
String cleanBillNumber(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');
String cleanText(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');

/// Problems that stop a row from being saved (shown as "✗ ..." on the row).
List<String> rowErrors(EntryDraft draft, DraftRow r, {Set<String> activePartyIds = const {}}) {
  final errors = <String>[];
  final party = draft.partyOf(r);
  if (party == null || party.isEmpty) {
    errors.add('Choose a party');
  } else if (activePartyIds.isNotEmpty && !activePartyIds.contains(party)) {
    errors.add('This party is switched off');
  }
  final amount = r.amountText.trim();
  if (amount.isEmpty) {
    errors.add('Amount required');
  } else if (amount.startsWith('-')) {
    errors.add('Amount must be more than zero');
  } else {
    try {
      final p = parseRupeesToPaise(amount);
      if (p == 0) errors.add('Amount must be more than zero');
    } on MoneyException catch (e) {
      errors.add(switch (e.code) {
        'too_many_decimals' => 'Use at most 2 digits after the point',
        'too_large' => 'Amount is too large',
        _ => 'Amount should be a number, like 1500 or 1500.50',
      });
    }
  }
  if (cleanBillNumber(r.billNumber).length > 40) errors.add('Bill number is too long (max 40)');
  if (cleanText(r.description).length > 200) errors.add('Description is too long (max 200)');
  final date = draft.dateOf(r);
  try {
    parseBusinessDate(date);
  } on MoneyException {
    errors.add('Date is not valid');
  }
  if (r.duplicateAck && cleanText(r.duplicateReason).length < 3) {
    errors.add('Write a short reason for saving the duplicate');
  }
  return errors;
}

/// Rows that repeat an earlier row's party + bill number inside this draft (row id -> earlier row number, 1-based).
Map<String, int> duplicatesInsideDraft(EntryDraft draft) {
  final seen = <String, int>{};
  final dups = <String, int>{};
  final filled = draft.rows;
  for (var i = 0; i < filled.length; i++) {
    final r = filled[i];
    final key = billNumberKey(r.billNumber);
    final party = draft.partyOf(r);
    if (r.isBlank || key.isEmpty || party == null) continue;
    final k = '$party|$key';
    if (seen.containsKey(k)) {
      dups[r.id] = seen[k]!;
    } else {
      seen[k] = i + 1;
    }
  }
  return dups;
}

/// Splits rows into save chunks: at most [maxParties] distinct parties and [maxRows] rows
/// each (Firestore rules may read at most 20 documents per save: member, audit, entry
/// batch and one per party). Keeps the typed order.
List<List<DraftRow>> planChunks(EntryDraft draft, List<DraftRow> rows, {int maxParties = 15, int maxRows = 200}) {
  final chunks = <List<DraftRow>>[];
  var current = <DraftRow>[];
  var parties = <String>{};
  for (final r in rows) {
    final p = draft.partyOf(r)!;
    final newParty = !parties.contains(p);
    if (current.isNotEmpty && (current.length >= maxRows || (newParty && parties.length >= maxParties))) {
      chunks.add(current);
      current = <DraftRow>[];
      parties = <String>{};
    }
    current.add(r);
    parties.add(p);
  }
  if (current.isNotEmpty) chunks.add(current);
  return chunks;
}
