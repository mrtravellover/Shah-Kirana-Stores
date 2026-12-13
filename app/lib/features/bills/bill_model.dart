import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/money/money.dart';

/// A purchase bill. Stored at businesses/{b}/bills/{id}; id is fixed when the row is drafted.
class Bill {
  const Bill({
    required this.id,
    required this.partyId,
    required this.billNumber,
    required this.description,
    required this.billDate,
    required this.originalPaise,
    required this.remainingPaise,
    required this.status,
    required this.createdBy,
    this.returnedPaise = 0,
    this.discountedPaise = 0,
    this.creditedPaise = 0,
    this.paidPaise = 0,
    this.entryBatchId = '',
    this.createdAt,
    this.duplicateReason = '',
    this.reversedAt,
    this.reversedBy,
    this.reversalReason,
    this.replacesBillId,
    this.replacedByBillId,
  });

  final String id;
  final String partyId;
  final String billNumber;
  final String description;
  final String billDate; // YYYY-MM-DD
  final int originalPaise;
  final int returnedPaise;
  final int discountedPaise;
  final int creditedPaise;
  final int paidPaise;
  final int remainingPaise;
  final String status; // open | partial | settled | reversed
  final String createdBy;
  final String entryBatchId;
  final DateTime? createdAt;
  final String duplicateReason;
  final DateTime? reversedAt;
  final String? reversedBy;
  final String? reversalReason;
  final String? replacesBillId;
  final String? replacedByBillId;

  bool get isReversed => status == 'reversed';
  bool get isOpen => status == 'open' || status == 'partial';

  /// Nothing (return, discount, credit, payment) posted against it: it may be reversed/corrected.
  bool get untouched =>
      status == 'open' && returnedPaise == 0 && discountedPaise == 0 && creditedPaise == 0 && paidPaise == 0;

  String get label => billNumber.isEmpty ? 'Bill (no number)' : 'Bill $billNumber';

  String get statusLabel => switch (status) {
        'open' => 'Unpaid',
        'partial' => 'Partly settled',
        'settled' => 'Settled',
        'reversed' => 'Reversed',
        _ => status,
      };

  static DateTime? _time(Object? v) => v is Timestamp ? v.toDate() : null;
  static int _int(Object? v) => (v as num?)?.toInt() ?? 0;

  factory Bill.fromMap(String id, Map<String, dynamic> d) => Bill(
        id: id,
        partyId: d['partyId'] as String? ?? '',
        billNumber: d['billNumber'] as String? ?? '',
        description: d['description'] as String? ?? '',
        billDate: d['billDate'] as String? ?? '',
        originalPaise: _int(d['originalAmountPaise']),
        returnedPaise: _int(d['returnedPaise']),
        discountedPaise: _int(d['discountedPaise']),
        creditedPaise: _int(d['creditedPaise']),
        paidPaise: _int(d['paidPaise']),
        remainingPaise: _int(d['remainingPaise']),
        status: d['status'] as String? ?? 'open',
        createdBy: d['createdBy'] as String? ?? '',
        entryBatchId: d['entryBatchId'] as String? ?? '',
        createdAt: _time(d['createdAt']),
        duplicateReason: d['duplicateReason'] as String? ?? '',
        reversedAt: _time(d['reversedAt']),
        reversedBy: d['reversedBy'] as String?,
        reversalReason: d['reversalReason'] as String?,
        replacesBillId: d['replacesBillId'] as String?,
        replacedByBillId: d['replacedByBillId'] as String?,
      );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "2026-12-13" -> "13 Dec 2026" (PRD date format). Returns the input if it is not a date.
String formatBusinessDate(String date, {bool withYear = true}) {
  try {
    final (y, m, d) = parseBusinessDate(date);
    return withYear ? '$d ${_months[m - 1]} $y' : '$d ${_months[m - 1]}';
  } on MoneyException {
    return date;
  }
}

/// Today's business date in India (Asia/Kolkata, UTC+5:30, no daylight saving).
String todayInIndia([DateTime? now]) =>
    businessDate((now ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30)));

/// Start of today in India, as a UTC instant (for "entered today" queries).
DateTime startOfTodayInIndia([DateTime? now]) {
  final ist = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 5, minutes: 30));
  return DateTime.utc(ist.year, ist.month, ist.day).subtract(const Duration(hours: 5, minutes: 30));
}
