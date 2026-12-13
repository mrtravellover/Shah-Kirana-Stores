import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/money/money.dart';
import 'bill_model.dart';
import 'entry_draft.dart';

/// Goods returned to the vendor, or another credit (rate difference etc.) against one bill.
enum AdjKind {
  goodsReturn('purchaseReturns', 'return', 'returnedPaise', 'Goods returned'),
  credit('credits', 'credit', 'creditedPaise', 'Other credit');

  const AdjKind(this.collection, this.wire, this.billField, this.label);
  final String collection;
  final String wire; // lastEventKind on the bill; audit entityType
  final String billField;
  final String label;
}

/// A posted (or reversed) return / credit. Stored at businesses/{b}/{purchaseReturns|credits}/{id}.
class Adjustment {
  const Adjustment({
    required this.id,
    required this.kind,
    required this.partyId,
    required this.billId,
    required this.date,
    required this.amountPaise,
    required this.note,
    required this.status,
    required this.createdBy,
    this.referenceNumber = '',
    this.createdAt,
    this.reversedAt,
    this.reversedBy,
    this.reversalReason,
  });

  final String id;
  final AdjKind kind;
  final String partyId;
  final String billId;
  final String date; // YYYY-MM-DD
  final int amountPaise;
  final String note;
  final String referenceNumber;
  final String status; // posted | reversed
  final String createdBy;
  final DateTime? createdAt;
  final DateTime? reversedAt;
  final String? reversedBy;
  final String? reversalReason;

  bool get isReversed => status == 'reversed';

  static DateTime? _time(Object? v) => v is Timestamp ? v.toDate() : null;

  factory Adjustment.fromMap(AdjKind kind, String id, Map<String, dynamic> d) => Adjustment(
        id: id,
        kind: kind,
        partyId: d['partyId'] as String? ?? '',
        billId: d['billId'] as String? ?? '',
        date: d['date'] as String? ?? '',
        amountPaise: (d['amountPaise'] as num?)?.toInt() ?? 0,
        note: d['note'] as String? ?? '',
        referenceNumber: d['referenceNumber'] as String? ?? '',
        status: d['status'] as String? ?? 'posted',
        createdBy: d['createdBy'] as String? ?? '',
        createdAt: _time(d['createdAt']),
        reversedAt: _time(d['reversedAt']),
        reversedBy: d['reversedBy'] as String?,
        reversalReason: d['reversalReason'] as String?,
      );
}

/// The bill's new figures after posting (delta > 0) or reversing (delta < 0) an adjustment.
/// Mirrors adjustOk in firestore.rules.
Map<String, Object> billAfterAdjustment(Bill bill, AdjKind kind, int deltaPaise) {
  final returned = bill.returnedPaise + (kind == AdjKind.goodsReturn ? deltaPaise : 0);
  final credited = bill.creditedPaise + (kind == AdjKind.credit ? deltaPaise : 0);
  final remaining = bill.originalPaise - returned - bill.discountedPaise - credited - bill.paidPaise;
  return {
    'returnedPaise': returned,
    'creditedPaise': credited,
    'remainingPaise': remaining,
    'status': remaining == 0 ? 'settled' : (remaining == bill.originalPaise ? 'open' : 'partial'),
  };
}

/// Problems with a new return / credit, in plain words (empty = OK). Checked again by the rules.
List<String> adjustmentErrors(Bill bill, {required String amountText, required String note, required String date}) {
  final errors = <String>[];
  if (bill.isReversed) errors.add('This bill is reversed');
  final t = amountText.trim();
  if (t.isEmpty) {
    errors.add('Amount required');
  } else if (t.startsWith('-')) {
    errors.add('Amount must be more than zero');
  } else {
    try {
      final p = parseRupeesToPaise(t);
      if (p == 0) {
        errors.add('Amount must be more than zero');
      } else if (p > bill.remainingPaise) {
        errors.add('More than the ${formatPaise(bill.remainingPaise)} still due on this bill');
      }
    } on MoneyException catch (e) {
      errors.add(switch (e.code) {
        'too_many_decimals' => 'Use at most 2 digits after the point',
        'too_large' => 'Amount is too large',
        _ => 'Amount should be a number, like 1500 or 1500.50',
      });
    }
  }
  if (cleanText(note).length < 3) errors.add('Write a short note (at least 3 letters)');
  try {
    parseBusinessDate(date);
  } on MoneyException {
    errors.add('Choose a date');
  }
  return errors;
}
